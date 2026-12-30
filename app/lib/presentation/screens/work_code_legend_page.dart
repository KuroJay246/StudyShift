import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../application/work_code_references.dart';
import '../../domain/roster_association.dart';
import '../../domain/schedule.dart';
import '../../domain/shift_refresh.dart';
import '../../domain/supervisor_profile.dart';
import '../../domain/work_code_legend.dart';
import '../../domain/work_directory_preferences.dart';
import '../../domain/work_details_text.dart';
import '../../domain/work_occurrence_coworkers.dart';
import '../design/studyshift_spacing.dart';
import '../schedule_format.dart' show formatInterval, workListCode;
import '../widgets/roster_team.dart';
import '../widgets/schedule_details_sheet.dart';
import 'work_directory_settings_page.dart';

class WorkCodeLegendPage extends ConsumerStatefulWidget {
  const WorkCodeLegendPage({super.key});

  @override
  ConsumerState<WorkCodeLegendPage> createState() => _WorkCodeLegendPageState();
}

enum _LegendSection { codes, supervisors, coworkers }

enum _CodeSearchScope { code, details, all }

String _directoryCode(String code) =>
    code.replaceAll(RegExp(r'\s+'), '').toUpperCase();

// Compare bounded periods by end first, just like Smart Import. Keep the
// existing start-date policy for open-ended definitions and preserve ties.
List<WorkCodeLegend> _currentDirectory(List<WorkCodeLegend> entries) {
  (String, String) key(WorkCodeLegend entry) =>
      (entry.employer.trim().toLowerCase(), _directoryCode(entry.code));
  final latestEnd = <(String, String), CivilDate>{};
  for (final entry in entries) {
    final end = entry.effectiveEndDate;
    if (entry.effectiveStartDate == null || end == null) continue;
    final identity = key(entry);
    final previous = latestEnd[identity];
    if (previous == null || end.compareTo(previous) > 0) {
      latestEnd[identity] = end;
    }
  }
  final candidates = entries.where((entry) =>
      entry.effectiveStartDate == null ||
      entry.effectiveEndDate == null ||
      entry.effectiveEndDate == latestEnd[key(entry)]);
  final latestStart = <(String, String), CivilDate>{};
  for (final entry in candidates) {
    final start = entry.effectiveStartDate;
    if (start == null) continue;
    final identity = key(entry);
    final previous = latestStart[identity];
    if (previous == null || start.compareTo(previous) > 0) {
      latestStart[identity] = start;
    }
  }
  return candidates
      .where((entry) => entry.effectiveStartDate == latestStart[key(entry)])
      .toList(growable: false);
}

// Never infer a roster definition from previous shifts.
List<ScheduleItem> _currentCodeObservationItems(
  List<ScheduleItem> items,
  List<WorkCodeLegend> definitions,
) {
  final definedCodes = <(String, String), List<WorkCodeLegend>>{};
  (String, String) keyFor(String? employer, String code) =>
      (employer?.trim().toLowerCase() ?? '', _directoryCode(code));
  for (final definition in definitions) {
    if (definition.effectiveStartDate == null &&
        definition.timeWindows.isEmpty &&
        nonTimedRosterCategory(definition) == null) {
      continue;
    }
    final key = keyFor(definition.employer, definition.code);
    definedCodes.putIfAbsent(key, () => []).add(definition);
  }
  return items
      .where((item) {
        // A one-off cover assignment is not evidence of a roster definition.
        // Keep the original occurrence available to history and team lookups.
        if (item.workCategory == WorkCategory.callOut) return false;
        if (item.kind != ScheduleKind.work) return true;
        final code = item.code?.trim();
        if (code == null || code.isEmpty) return true;
        final variants = definedCodes[keyFor(item.employerName, code)];
        if (variants == null) return true;
        return variants.any((definition) {
          if (definition.effectiveStartDate != null) return false;
          final windows = definition.timeWindows;
          if (windows.isEmpty && nonTimedRosterCategory(definition) == null) {
            return true;
          }
          if (windows.length != item.intervals.length) return false;
          for (var index = 0; index < windows.length; index++) {
            final interval = item.intervals[index];
            final window = windows[index];
            if (interval.startDayOffset != 0 ||
                interval.startMinute != window.startMinute ||
                interval.endMinute != window.endMinute ||
                interval.endDayOffset != window.endDayOffset) {
              return false;
            }
          }
          return true;
        });
      })
      .toList(growable: false);
}

extension on _CodeSearchScope {
  String get label => switch (this) {
    _CodeSearchScope.code => 'Shift code',
    _CodeSearchScope.details => 'Details',
    _CodeSearchScope.all => 'Code + details',
  };

  String get placeholder => switch (this) {
    _CodeSearchScope.code => 'Search by code prefix',
    _CodeSearchScope.details => 'Search code details',
    _CodeSearchScope.all => 'Search codes and details',
  };

  String get helper => switch (this) {
    _CodeSearchScope.code => 'Matches the beginning of a code, ignoring case.',
    _CodeSearchScope.details =>
      'Company, assignment, times or reference IDs. Dates excluded.',
    _CodeSearchScope.all => 'Matches code prefixes or details. Dates excluded.',
  };
}

class _CoworkerShiftData {
  const _CoworkerShiftData({
    required this.shift,
    required this.date,
    required this.team,
  });

  final ScheduleItem shift;
  final CivilDate date;
  final RosterTeam team;
}

class _WorkCodeLegendPageState extends ConsumerState<WorkCodeLegendPage> {
  final _search = TextEditingController();
  _LegendSection _section = _LegendSection.codes;
  _CodeSearchScope _codeSearchScope = _CodeSearchScope.code;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _edit([WorkCodeLegend? current]) async {
    // Seed only a new manual entry. An existing blank employer is intentional.
    final workplace = current == null
        ? ref.read(appPreferencesProvider).value?.personalization.work.workplace
        : null;
    await showDialog<void>(
      context: context,
      builder: (_) => WorkCodeLegendEditorDialog(
        current: current,
        defaultEmployer: workplace,
      ),
    );
  }

  Future<void> _editCodeFromDetails(
    BuildContext sheetContext,
    _CodeCardData data,
    String summary,
    List<String> flights,
    bool use24Hour,
  ) async {
    Navigator.pop(sheetContext);
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    if (data.definitions.isEmpty) {
      await _define(
        WorkCodeLegend(
          id: 'legend-observed-${(data.employerName ?? 'general').toLowerCase().replaceAll(RegExp(r'[^a-z0-9-]'), '-')}-${data.code.toLowerCase().replaceAll(RegExp(r'[^a-z0-9-]'), '-')}',
          code: data.code,
          employer: data.employerName ?? '',
          assignmentDetails: summary,
          flightIds: flights,
        ),
      );
    } else if (data.definitions.length == 1) {
      await _edit(data.definitions.single);
    } else {
      final selected = await showDialog<WorkCodeLegend>(
        context: context,
        builder: (selectionContext) => AlertDialog(
          title: const Text('Edit a schedule variant'),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(selectionContext).height * .55,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final definition in data.sortedDefinitions)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        definition.employer.trim().isEmpty
                            ? 'General schedule'
                            : definition.employer,
                      ),
                      subtitle: Text(
                        _variantLabel(selectionContext, definition, use24Hour),
                      ),
                      onTap: () => Navigator.pop(selectionContext, definition),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(selectionContext),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
      if (selected != null && mounted) await _edit(selected);
    }
  }

  Future<void> _define(WorkCodeLegend suggestion) async {
    await showDialog<void>(
      context: context,
      builder: (_) => WorkCodeLegendEditorDialog(suggestion: suggestion),
    );
  }

  Future<void> _editSupervisor([SupervisorProfile? current]) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _SupervisorProfileDialog(current: current),
    );
  }

  Future<void> _deleteSupervisor(SupervisorProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove supervisor?'),
        content: Text(
          '${profile.name} will be removed from the supervisor list. Saved shifts keep their existing supervisor details.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(supervisorRepositoryProvider).delete(profile.id);
    }
  }

  // Codes and times can match even when assignments or references differ.
  static String _variantLabel(
    BuildContext context,
    WorkCodeLegend item,
    bool use24Hour,
  ) {
    final windows = [...item.timeWindows]
      ..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    return [
      item.assignmentDetails.trim(),
      windows
          .map((window) => _formatWorkWindow(context, window, use24Hour))
          .join(' / '),
      item.flightIds.join(', '),
    ].where((text) => text.isNotEmpty).join('\n');
  }

  Future<void> _delete(WorkCodeLegend item, bool use24Hour) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${item.code}?'),
        scrollable: true,
        content: Text(
          [
            item.employer.trim(),
            _variantLabel(context, item, use24Hour),
            '\nSaved shifts will keep their original details.',
          ].where((line) => line.isNotEmpty).join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(workCodeLegendRepositoryProvider).delete(item.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final legend = ref.watch(workCodeLegendsProvider);
    final schedules = ref.watch(scheduleItemsProvider);
    final supervisors = ref.watch(supervisorProfilesProvider);
    final preferences = ref.watch(appPreferencesProvider);
    final use24Hour =
        preferences.asData?.value.use24HourTime ??
        MediaQuery.alwaysUse24HourFormatOf(context);
    final query = _search.text.trim().toLowerCase();
    final directory = preferences.asData?.value.workDirectory;
    final enabledSections =
        directory?.enabledSections ??
        WorkDirectoryPreferences.defaults.enabledSections;
    final selectedSection =
        enabledSections.any((section) => section.id.name == _section.name)
        ? _section
        : enabledSections.isEmpty
        ? null
        : _LegendSection.values.firstWhere(
            (section) => section.name == enabledSections.first.id.name,
          );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Work directory'),
        actions: [
          if (selectedSection != null &&
              selectedSection != _LegendSection.coworkers)
            IconButton(
              tooltip: selectedSection == _LegendSection.codes
                  ? 'Add shift code'
                  : 'Add supervisor',
              onPressed: selectedSection == _LegendSection.codes
                  ? _edit
                  : _editSupervisor,
              icon: const Icon(Icons.add_rounded),
            ),
        ],
      ),
      body: Column(
        children: [
          if (selectedSection == null)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('No work directory sections are shown.'),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const WorkDirectorySettingsPage(),
                          ),
                        ),
                        child: const Text('Choose sections'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            _sectionPicker(context, enabledSections, selectedSection),
            Expanded(
              child: selectedSection == _LegendSection.codes
                  ? legend.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (error, _) => _loadFailure(
                        'Your shift codes could not be loaded.',
                        () => ref.invalidate(workCodeLegendsProvider),
                      ),
                      data: (items) => schedules.when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (error, _) => _loadFailure(
                          'Saved work shifts could not be loaded.',
                          () => ref.invalidate(scheduleItemsProvider),
                        ),
                        data: (scheduleItems) {
                          final current = _currentDirectory(items);
                          return _buildLegendContent(
                            context,
                            current,
                            observedWorkCodeReferences(
                              _currentCodeObservationItems(
                                scheduleItems,
                                current,
                              ),
                            ),
                            query.isEmpty
                                ? shiftRefreshSuggestions(scheduleItems)
                                : const [],
                            query,
                            use24Hour,
                          );
                        },
                      ),
                    )
                  : selectedSection == _LegendSection.supervisors
                  ? supervisors.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (error, _) => _loadFailure(
                        'Supervisor contacts could not be loaded.',
                        () => ref.invalidate(supervisorProfilesProvider),
                      ),
                      data: (items) => _buildSupervisorContent(items, query),
                    )
                  : schedules.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (error, _) => _loadFailure(
                        'Roster coworker details could not be loaded.',
                        () => ref.invalidate(scheduleItemsProvider),
                      ),
                      data: (items) => ref
                          .watch(workOccurrenceCoworkersProvider)
                          .when(
                            loading: () => const Center(
                              child: CircularProgressIndicator(),
                            ),
                            error: (error, _) => _loadFailure(
                              'Occurrence coworker details could not be loaded.',
                              () => ref.invalidate(
                                workOccurrenceCoworkersProvider,
                              ),
                            ),
                            data: (assignments) => _buildCoworkerContent(
                              items,
                              assignments,
                              query,
                              supervisors.asData?.value ?? const [],
                              use24Hour,
                            ),
                          ),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionPicker(
    BuildContext context,
    List<WorkDirectorySectionPreference> sections,
    _LegendSection selected,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Row(
      children: [
        for (final preference in sections)
          Builder(
            builder: (context) {
              final section = _LegendSection.values.firstWhere(
                (value) => value.name == preference.id.name,
              );
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Semantics(
                    button: true,
                    selected: selected == section,
                    child: Material(
                      color: selected == section
                          ? Theme.of(context).colorScheme.secondaryContainer
                          : Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setState(() {
                          _section = section;
                          _codeSearchScope = _CodeSearchScope.code;
                          _search.clear();
                        }),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 11,
                            horizontal: 3,
                          ),
                          child: Text(
                            preference.label,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  fontWeight: selected == section
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    ),
  );

  Widget _buildCoworkerContent(
    List<ScheduleItem> items,
    List<WorkOccurrenceCoworkers> occurrenceAssignments,
    String query,
    List<SupervisorProfile> supervisorProfiles,
    bool use24Hour,
  ) {
    SupervisorProfile? matchedSupervisorFor(
      String coworker,
      ScheduleItem shift,
    ) {
      // A saved directory profile alone does not establish that this person
      // supervised this particular occurrence. Require the shift's explicit
      // supervisor assignment as well as the linked coworker entry.
      final assignedSupervisor = shift.supervisorName?.trim() ?? '';
      final assignedKey = normalizeSupervisorName(assignedSupervisor);
      if (assignedKey.isEmpty ||
          normalizeSupervisorName(coworker) != assignedKey) {
        return null;
      }
      final matches = supervisorProfiles
          .where(
            (profile) => normalizeSupervisorName(profile.name) == assignedKey,
          )
          .toList(growable: false);
      return matches.length == 1 ? matches.single : null;
    }

    final shiftsById = {
      for (final item in items)
        if (item.kind == ScheduleKind.work) item.id: item,
    };
    final shiftDates = <(String, CivilDate), _CoworkerShiftData>{};
    for (final assignment in occurrenceAssignments) {
      final shift = shiftsById[assignment.shiftItemId];
      if (shift == null ||
          (assignment.coworkers.isEmpty && assignment.associations.isEmpty)) {
        continue;
      }
      final date = assignment.occurrenceDate;
      shiftDates[(shift.id, date)] = _CoworkerShiftData(
        shift: shift,
        date: date,
        team: RosterTeam.forShift(shift, date, assignment),
      );
    }
    // Earlier corrected physical roster cells saved the source-backed names
    // on the one dated shift but missed the separate occurrence link. Show
    // only that documented original date, never inferred recurring dates.
    for (final shift in items) {
      final provenance = shift.importProvenance;
      if (shift.kind != ScheduleKind.work ||
          (shift.workCategory != WorkCategory.shift &&
              shift.workCategory != WorkCategory.callOut) ||
          shift.recurrence != null ||
          shift.coworkers.isEmpty ||
          provenance == null ||
          !provenance.uid.startsWith('roster-correction-') ||
          provenance.uid != shift.id ||
          !provenance.sourceText.startsWith('Roster cell ') ||
          shiftDates.containsKey((shift.id, shift.startDate))) {
        continue;
      }
      shiftDates[(shift.id, shift.startDate)] = _CoworkerShiftData(
        shift: shift,
        date: shift.startDate,
        team: RosterTeam.forShift(
          shift,
          shift.startDate,
          null,
          legacy: shift.coworkers,
        ),
      );
    }

    final shifts =
        shiftDates.values.where((entry) {
          if (entry.team.isEmpty) return false;
          if (query.isEmpty) return true;
          return [
            entry.shift.title,
            entry.shift.code ?? '',
            entry.shift.supervisorName ?? '',
            entry.date.toString(),
            ...entry.team.names,
            for (final a in entry.team.assignments) ...[a.name, a.description],
          ].join(' ').toLowerCase().contains(query);
        }).toList()..sort((a, b) {
          final byDate = b.date.compareTo(a.date);
          if (byDate != 0) return byDate;
          final aStart = a.shift.intervals.isEmpty
              ? 0
              : a.shift.intervals.first.startMinute;
          final bStart = b.shift.intervals.isEmpty
              ? 0
              : b.shift.intervals.first.startMinute;
          if (aStart != bStart) return aStart.compareTo(bStart);
          return a.shift.title.compareTo(b.shift.title);
        });
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: 'Search coworkers',
              hintMaxLines: 2,
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      onPressed: () {
                        _search.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.clear_rounded),
                    ),
            ),
          ),
        ),
        Expanded(
          child: shifts.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            query.isEmpty
                                ? Icons.groups_outlined
                                : Icons.search_off_rounded,
                            size: 44,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            query.isEmpty
                                ? 'No coworker assignments yet'
                                : 'No matching coworkers',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            query.isEmpty
                                ? 'Coworkers appear here when a roster import matches names to a shift code and date, or when you add names to a shift.'
                                : 'Try another name, shift code, or date.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: shifts.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final entry = shifts[index];
                    final shift = entry.shift;
                    final date = MaterialLocalizations.of(context)
                        .formatMediumDate(
                          DateTime(
                            entry.date.year,
                            entry.date.month,
                            entry.date.day,
                          ),
                        );
                    final times = [
                      for (final interval in shift.intervals)
                        _formatInterval(context, interval, use24Hour: use24Hour),
                    ];
                    final code = workListCode(shift, shift.title);
                    final coworkerCounts = <String, int>{};
                    for (final coworker in entry.team.names) {
                      coworkerCounts.update(
                        coworker,
                        (count) => count + 1,
                        ifAbsent: () => 1,
                      );
                    }
                    final names = coworkerCounts.keys.toList()..sort();
                    return Card(
                      child: ExpansionTile(
                        key: ValueKey(
                          'coworker-shift-${shift.id}-${entry.date}',
                        ),
                        title: Text(shift.title),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(date),
                              if (code != null) Text('Code · $code'),
                              if (times.length > 1) const Text('Split shift'),
                              for (final time in times) _DirectoryTimeRange(time),
                              const SizedBox(height: 4),
                              Text(
                                entry.team.summary,
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                            ],
                          ),
                        ),
                        childrenPadding: const EdgeInsets.fromLTRB(
                          16,
                          0,
                          16,
                          16,
                        ),
                        children: [
                          if (shift.supervisorName?.trim().isNotEmpty == true)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  bottom: StudyShiftSpacing.x2,
                                ),
                                child: Text(
                                  'Supervisor: ${shift.supervisorName!.trim()}',
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                              ),
                            ),
                          for (final a in entry.team.assignments)
                            RosterAssignmentRow(a, use24Hour: use24Hour),
                          if (names.isNotEmpty)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  for (final name in names) ...[
                                    if (matchedSupervisorFor(name, shift)
                                        case final supervisor?)
                                      Tooltip(
                                        message:
                                            supervisor.type ==
                                                SupervisorType.acting
                                            ? 'Acting supervisor'
                                            : 'Permanent supervisor',
                                        child: Chip(
                                          avatar: const Icon(
                                            Icons.star_rounded,
                                            size: 18,
                                          ),
                                          label: Text(
                                            coworkerCounts[name]! > 1
                                                ? '$name ×${coworkerCounts[name]}'
                                                : name,
                                          ),
                                        ),
                                    )
                                  else
                                    Chip(
                                      label: Text(
                                        coworkerCounts[name]! > 1
                                            ? '$name ×${coworkerCounts[name]}'
                                            : name,
                                      ),
                                    ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: StudyShiftSpacing.x2),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: () {
                                showScheduleDetails(
                                  context,
                                  ref,
                                  shift,
                                  occurrenceDate: entry.date,
                                );
                              },
                              icon: const Icon(Icons.open_in_new_rounded),
                              label: const Text('View shift details'),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _loadFailure(String message, VoidCallback retry) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline_rounded, size: 40),
          const SizedBox(height: 12),
          Text(message),
          TextButton(onPressed: retry, child: const Text('Try again')),
        ],
      ),
    ),
  );

  Widget _buildSupervisorContent(
    List<SupervisorProfile> profiles,
    String query,
  ) {
    final filtered = profiles
        .where(
          (profile) =>
              query.isEmpty ||
              '${profile.name} ${profile.phone} ${profile.notes} ${profile.type.name}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList(growable: false);
    final permanent = filtered
        .where((profile) => profile.type == SupervisorType.permanent)
        .toList(growable: false);
    final acting = filtered
        .where((profile) => profile.type == SupervisorType.acting)
        .toList(growable: false);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: 'Search',
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      onPressed: () {
                        _search.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.clear_rounded),
                    ),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Text(
                '${filtered.length} ${filtered.length == 1 ? 'supervisor' : 'supervisors'}',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              if (profiles.isEmpty)
                _emptySupervisorsCard()
              else if (filtered.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: Text('No matching supervisors. Try another search.'),
                  ),
                )
              else ...[
                if (permanent.isNotEmpty) ...[
                  _supervisorGroupTitle(context, 'Permanent supervisors'),
                  const SizedBox(height: StudyShiftSpacing.x2),
                  for (var index = 0; index < permanent.length; index++) ...[
                    _supervisorCard(permanent[index]),
                    if (index < permanent.length - 1)
                      const SizedBox(height: StudyShiftSpacing.x3),
                  ],
                ],
                if (acting.isNotEmpty) ...[
                  if (permanent.isNotEmpty)
                    const SizedBox(height: StudyShiftSpacing.x4),
                  _supervisorGroupTitle(context, 'Acting supervisors'),
                  const SizedBox(height: StudyShiftSpacing.x2),
                  for (var index = 0; index < acting.length; index++) ...[
                    _supervisorCard(acting[index]),
                    if (index < acting.length - 1)
                      const SizedBox(height: StudyShiftSpacing.x3),
                  ],
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _emptySupervisorsCard() => Card(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          const Icon(Icons.badge_outlined, size: 40),
          const SizedBox(height: 12),
          Text(
            'No supervisors saved',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          const Text(
            'Save supervisor names and optional contact details to choose them on a shift.',
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _editSupervisor,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add supervisor'),
          ),
        ],
      ),
    ),
  );

  Widget _supervisorCard(SupervisorProfile profile) => Card(
    child: ListTile(
      leading: CircleAvatar(
        child: Text(profile.name.characters.first.toUpperCase()),
      ),
      title: Text(profile.name),
      subtitle: profile.phone.isEmpty && profile.notes.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (profile.phone.isNotEmpty) Text(profile.phone),
                if (profile.notes.isNotEmpty)
                  Text(
                    profile.notes,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
      isThreeLine: profile.phone.isNotEmpty || profile.notes.isNotEmpty,
      trailing: PopupMenuButton<String>(
        tooltip: 'Actions for ${profile.name}',
        onSelected: (action) => action == 'edit'
            ? _editSupervisor(profile)
            : _deleteSupervisor(profile),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'edit', child: Text('Edit')),
          PopupMenuItem(value: 'delete', child: Text('Remove')),
        ],
      ),
    ),
  );

  Widget _supervisorGroupTitle(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: Text(
      title,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(fontWeight: FontWeight.w700),
    ),
  );

  static String _formatInterval(
    BuildContext context,
    EventInterval interval, {
    required bool use24Hour,
  }) {
    final start = _formatPatternOffset(context, interval.startMinute, use24Hour: use24Hour);
    final end = _formatPatternOffset(context, interval.endMinute, use24Hour: use24Hour);
    final dayOffset = interval.endDayOffset - interval.startDayOffset;
    final overnight =
        dayOffset > 0 || interval.endMinute <= interval.startMinute;
    return '$start – $end${overnight ? ' (+${dayOffset > 0 ? dayOffset : 1} day)' : ''}';
  }

  static String _formatWorkWindow(
    BuildContext context,
    WorkCodeTimeWindow window,
    bool use24Hour,
  ) => _formatPatternInterval(
    context,
    (window.startMinute, window.endMinute, window.endDayOffset),
    use24Hour: use24Hour,
  );

  Widget _buildLegendContent(
    BuildContext context,
    List<WorkCodeLegend> definitions,
    List<ObservedWorkCodeReference> observed,
    List<ShiftRefresh> refreshes,
    String query,
    bool use24Hour,
  ) {
    final byCode = <String, _CodeCardData>{};
    _CodeCardData dataFor(String code, String? employerName) {
      final employer = employerName?.trim() ?? '';
      final normalizedCode = _directoryCode(code);
      final key = normalizedCode.toLowerCase();
      final data = byCode.putIfAbsent(key, () => _CodeCardData(normalizedCode));
      if (employer.isNotEmpty) data.employerNames.add(employer);
      return data;
    }

    for (final definition in definitions) {
      final data = dataFor(definition.code, definition.employer);
      data.definitions.add(definition);
      data.details.add(definition.assignmentDetails.trim());
      if (definition.timeWindows.isNotEmpty) {
        data.addTimePattern(
          [
            for (final window in definition.timeWindows)
              (window.startMinute, window.endMinute, window.endDayOffset),
          ],
          employer: definition.employer,
          definitionId: definition.id,
        );
      }
      data.flightIds.addAll(
        definition.flightIds
            .map((id) => id.trim())
            .where((id) => id.isNotEmpty),
      );
      for (final window in definition.timeWindows) {
        final label = _formatWorkWindow(context, window, use24Hour);
        data.addWindow(
          label,
          window.startMinute,
          employer: definition.employer,
        );
      }
    }
    for (final reference in observed) {
      final data = dataFor(reference.code, reference.employerName);
      final hasSavedMeaning = data.definitions.any(
        (entry) =>
            entry.employer.trim().toLowerCase() ==
                (reference.employerName ?? '').trim().toLowerCase() &&
            entry.assignmentDetails.trim().isNotEmpty,
      );
      if (!hasSavedMeaning) {
        data.details.addAll(
          reference.assignmentDetails
              .map((detail) => detail.trim())
              .where((detail) => detail.isNotEmpty),
        );
      }
      for (final pattern in reference.patterns) {
        try {
          data.addObservedPattern(
            reference.employerName ?? '',
            ObservedPatternView.fromPattern(pattern),
          );
        } on ArgumentError {
          data.requiresPatternReview = true;
        }
        data.addTimePattern(
          pattern.intervals
              .map(
                (interval) => (
                  interval.startMinute,
                  interval.endMinute,
                  interval.endDayOffset,
                ),
              )
              .toList(growable: false),
          employer: reference.employerName ?? '',
        );
        final window = pattern.intervals
            .map((interval) => _formatInterval(
                  context,
                  interval,
                  use24Hour: use24Hour,
                ))
            .join(' / ');
        if (window.isNotEmpty) {
          data.addWindow(
            window,
            pattern.intervals.isEmpty ? 0 : pattern.intervals.first.startMinute,
            employer: reference.employerName,
          );
        }
      }
      if (reference.unclassifiedWindows.isNotEmpty) {
        data.unclassifiedWindows.addAll(reference.unclassifiedWindows);
      }
    }

    for (final data in byCode.values) {
      final cleanedDetails = data.details
          .map((detail) => _removeRepeatedWindowText(detail, data.timePatterns))
          .where((detail) => detail.isNotEmpty && !isRosterSeparator(detail))
          .toSet();
      data.details
        ..clear()
        ..addAll(cleanedDetails);
    }

    final codeQuery = _directoryCode(query);
    final cards = <_CodeCardData>[];
    for (final data in byCode.values) {
      final detailSearchable = [
        ...data.employerNames,
        ...data.details,
        ...data.sortedWindows.map((window) => window.label),
        // Times hidden under roster history are not current shift times.
        // Keep searching visible windows for codes without a definition.
        if (data.definitions.isEmpty)
          for (final window in data.unclassifiedWindows)
            _formatInterval(context, window.interval, use24Hour: use24Hour),
        ...data.flightIds,
      ].join(' ').toLowerCase();
      final codeMatches = data.code.startsWith(codeQuery);
      final matches =
          query.isEmpty ||
          switch (_codeSearchScope) {
            _CodeSearchScope.code => codeMatches,
            _CodeSearchScope.details => detailSearchable.contains(query),
            _CodeSearchScope.all =>
              codeMatches || detailSearchable.contains(query),
          };
      if (matches) cards.add(data);
    }
    cards.sort((a, b) => a.code.toLowerCase().compareTo(b.code.toLowerCase()));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            key: const ValueKey('work-code-search'),
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: _codeSearchScope.placeholder,
              hintMaxLines: 4,
              maintainHintSize: false,
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (query.isNotEmpty)
                    IconButton(
                      tooltip: 'Clear search',
                      onPressed: () {
                        _search.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.clear_rounded),
                    ),
                  PopupMenuButton<_CodeSearchScope>(
                    key: const ValueKey('work-code-search-scope'),
                    tooltip: 'Search scope: ${_codeSearchScope.label}',
                    initialValue: _codeSearchScope,
                    onSelected: (scope) =>
                        setState(() => _codeSearchScope = scope),
                    icon: const Icon(Icons.tune_rounded),
                    itemBuilder: (context) => [
                      for (final scope in _CodeSearchScope.values)
                        PopupMenuItem(value: scope, child: Text(scope.label)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _codeSearchScope.helper,
              key: const ValueKey('work-code-search-help'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              if (refreshes.isNotEmpty)
                TextButton.icon(
                  icon: const Icon(Icons.history_rounded),
                  label: const Text('Review older split shifts'),
                  onPressed: () async {
                    final changed = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => _ShiftRefreshReview(
                          changes: refreshes,
                          use24Hour: use24Hour,
                        ),
                      ),
                    );
                    if (changed == true && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Shift details updated.')),
                      );
                    }
                  },
                ),
              if (query.isNotEmpty)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    '${cards.length} ${cards.length == 1 ? 'result' : 'results'}',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
              if (cards.isNotEmpty) ...[
                if (query.isNotEmpty) const SizedBox(height: 12),
                Text(
                  'Shift codes',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: StudyShiftSpacing.x2),
              ],
              if (cards.isEmpty && definitions.isEmpty && observed.isEmpty)
                _emptyReferenceCard(context)
              else if (cards.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: Text('No matching codes. Try another search.'),
                  ),
                )
              else
                for (var index = 0; index < cards.length; index++) ...[
                  _codeCard(
                    context,
                    cards[index],
                    showEmployer: cards[index].employerNames.length == 1,
                    use24Hour: use24Hour,
                  ),
                  if (index < cards.length - 1)
                    const SizedBox(height: StudyShiftSpacing.x3),
                ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _codeCard(
    BuildContext context,
    _CodeCardData data, {
    required bool showEmployer,
    required bool use24Hour,
  }) {
    final details = data.details.map(generalizeWorkDetails).toList()..sort();
    final patterns = data.sortedObservedPatterns;
    final summary = details.isEmpty ? '' : _groupSummary(details);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showCodeDetails(context, data, use24Hour: use24Hour),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (context, constraints) => Row(
                  children: [
                    Container(
                      constraints: BoxConstraints(
                        minWidth: 44,
                        maxWidth: constraints.maxWidth * 0.5,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        data.code,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: Theme.of(context).colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: summary.isEmpty
                          ? const SizedBox.shrink()
                          : Text(
                              summary,
                              style: Theme.of(context).textTheme.titleMedium,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                    ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
              if (showEmployer && data.employerName != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    data.employerName!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              if (patterns.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (
                  var patternIndex = 0;
                  patternIndex < (patterns.length < 2 ? patterns.length : 2);
                  patternIndex++
                )
                  _observedPatternSummary(
                    context,
                    patterns[patternIndex],
                    patternIndex,
                    showEmployer: data.employerNames.length > 1,
                    use24Hour: use24Hour,
                  ),
                if (patterns.length > 2)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () =>
                          _showCodeDetails(context, data, use24Hour: use24Hour),
                      child: Text('View all times'),
                    ),
                  ),
              ],
              if (patterns.isEmpty && data.sortedSavedPatterns.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (
                  var index = 0;
                  index <
                      (data.sortedSavedPatterns.length < 2
                          ? data.sortedSavedPatterns.length
                          : 2);
                  index++
                )
                  _savedPatternSummary(
                    context,
                    data.sortedSavedPatterns[index].intervals,
                    index,
                    employer: data.employerNames.length > 1
                        ? data.sortedSavedPatterns[index].employer
                        : null,
                    use24Hour: use24Hour,
                  ),
                if (data.sortedSavedPatterns.length > 2)
                  TextButton(
                    onPressed: () =>
                        _showCodeDetails(context, data, use24Hour: use24Hour),
                    child: Text(
                      'View all times',
                    ),
                  ),
              ],
              if (data.unclassifiedWindows.isNotEmpty && data.definitions.isNotEmpty)
                TextButton(
                  onPressed: () =>
                      _showCodeDetails(context, data, use24Hour: use24Hour),
                  child: const Text('View roster history'),
                ),
              if (data.unclassifiedWindows.isNotEmpty && data.definitions.isEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Separate times from saved shifts.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                for (final window in data.unclassifiedWindows.take(2))
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      children: [
                        if (data.employerNames.length > 1 &&
                            window.employerName?.trim().isNotEmpty == true)
                          Text(
                            window.employerName!,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        Text(
                          _formatInterval(context, window.interval, use24Hour: use24Hour),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                if (data.unclassifiedWindows.length > 2)
                  TextButton(
                    onPressed: () =>
                        _showCodeDetails(context, data, use24Hour: use24Hour),
                    child: Text(
                      '+ ${data.unclassifiedWindows.length - 2} more saved time windows',
                    ),
                  ),
              ],
              if (data.requiresPatternReview)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Check the times on the original shift.',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showCodeDetails(
    BuildContext context,
    _CodeCardData data, {
    required bool use24Hour,
  }) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) {
      final patterns = data.sortedObservedPatterns;
      final samePattern = patterns.length == 1 &&
          data.definitions.length == 1 &&
          _matchesSavedPattern(patterns.single, data.definitions.single);
      final references = data.flightIds.toList()..sort();
      final details = data.details.map(generalizeWorkDetails).toList()..sort();
      final summary = _groupSummary(details);
      final additionalDetails = details
          .where((detail) => detail != summary)
          .toSet();
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  data.definitions.length > 1
                      ? '${data.code} · Schedule variants'
                      : '${data.code}${details.isEmpty ? '' : ' · ${_groupSummary(details)}'}',
                  style: Theme.of(sheetContext).textTheme.titleLarge,
                ),
                if (data.employerName != null && data.definitions.isEmpty) ...[
                  const SizedBox(height: 4),
                  Text(data.employerName!),
                ],
                const SizedBox(height: 16),
                if (data.definitions.isNotEmpty) ...[
                  if (data.definitions.length > 1) ...[
                    Text(
                      'Saved definitions',
                      style: Theme.of(sheetContext).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                  ],
                  for (
                    var index = 0;
                    index < data.sortedDefinitions.length;
                    index++
                  )
                    _scheduleVariantDetails(
                      sheetContext,
                      data.sortedDefinitions[index],
                      index < data.sortedDefinitions.length - 1,
                      use24Hour: use24Hour,
                      showAssignment: data.definitions.length > 1,
                    ),
                ],
                if (samePattern)
                  Text(
                    _observedDatesLabel(
                      sheetContext,
                      patterns.single.pattern.observedDateKeys,
                    ),
                    style: Theme.of(sheetContext).textTheme.bodySmall,
                  )
                else if (patterns.isNotEmpty) ...[
                  Text(
                    'Times from saved shifts',
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  for (var index = 0; index < patterns.length; index++)
                    _observedPatternDetail(
                      sheetContext,
                      patterns[index],
                      use24Hour: use24Hour,
                      showDivider: index < patterns.length - 1,
                    ),
                ],
                if (data.unclassifiedWindows.isNotEmpty)
                  _windowHistory(sheetContext, data, use24Hour),
                if (data.requiresPatternReview) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Check the original shifts to see which times belong together.',
                    style: Theme.of(sheetContext).textTheme.bodyMedium
                        ?.copyWith(
                          color: Theme.of(sheetContext).colorScheme.error,
                        ),
                  ),
                ],
                if (data.definitions.length <= 1 &&
                    additionalDetails.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(additionalDetails.join('\n')),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _editCodeFromDetails(
                          sheetContext,
                          data,
                          _groupSummary(details),
                          references,
                          use24Hour,
                        ),
                        icon: Icon(
                          data.definitions.isEmpty
                              ? Icons.add_rounded
                              : Icons.edit_outlined,
                        ),
                        label: Text(
                          data.definitions.isEmpty
                              ? 'Define shift code'
                              : data.definitions.length > 1
                              ? 'Edit a variant'
                              : 'Edit shift code',
                        ),
                      ),
                    ),
                    if (data.definitions.isNotEmpty)
                      PopupMenuButton<String>(
                        tooltip: 'Actions for ${data.code}',
                        onSelected: (definitionId) {
                          Navigator.pop(sheetContext);
                          Future<void>.delayed(Duration.zero, () {
                            for (final definition in data.definitions) {
                              if (definition.id == definitionId) {
                                _delete(definition, use24Hour);
                                break;
                              }
                            }
                          });
                        },
                        itemBuilder: (_) => [
                          for (final definition in data.sortedDefinitions)
                            PopupMenuItem(
                              value: definition.id,
                              child: Text(
                                data.definitions.length == 1
                                    ? 'Remove ${definition.code}'
                                    : 'Remove ${definition.employer.trim().isEmpty ? definition.code : definition.employer.trim()}\n'
                                          '${_variantLabel(sheetContext, definition, use24Hour)}',
                                maxLines: 5,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
                Align(
                  alignment: Alignment.center,
                  child: TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('Close'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  static bool _matchesSavedPattern(
    _ObservedPatternEntry observed,
    WorkCodeLegend saved,
  ) {
    final intervals = observed.pattern.intervals;
    final windows = saved.timeWindows;
    if (saved.employer.trim().toLowerCase() !=
            observed.employer.trim().toLowerCase() ||
        intervals.length != windows.length) {
      return false;
    }
    for (var i = 0; i < windows.length; i++) {
      final window = windows[i];
      if (intervals[i].startOffsetMinutes != window.startMinute ||
          intervals[i].endOffsetMinutes !=
              window.endMinute + window.endDayOffset * 1440) {
        return false;
      }
    }
    return true;
  }

  Widget _windowHistory(
    BuildContext sheetContext,
    _CodeCardData data,
    bool use24Hour,
  ) {
    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Separate times from saved shifts',
          style: Theme.of(sheetContext).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final window in data.unclassifiedWindows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '${MaterialLocalizations.of(sheetContext).formatMediumDate(DateTime(window.date.year, window.date.month, window.date.day))}${data.employerNames.length <= 1 || window.employerName == null ? '' : ' · ${window.employerName}'} · ${_formatInterval(sheetContext, window.interval, use24Hour: use24Hour)}',
            ),
          ),
      ],
    );
    if (data.definitions.isEmpty) return rows;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Roster history'),
      expandedAlignment: Alignment.centerLeft,
      children: [rows],
    );
  }

  static String _shortDetail(String detail) {
    final separator = detail.indexOf(' · ');
    return separator < 0 ? detail : detail.substring(0, separator);
  }

  static String _groupSummary(List<String> details) {
    if (details.isEmpty) return '';
    final summaries = details.map(_shortDetail).toSet().toList()..sort();
    if (summaries.length == 1) return summaries.first;

    var commonPrefix = summaries.first;
    for (final summary in summaries.skip(1)) {
      var length = 0;
      while (length < commonPrefix.length &&
          length < summary.length &&
          commonPrefix[length] == summary[length]) {
        length++;
      }
      commonPrefix = commonPrefix.substring(0, length);
    }
    final sharedMeaning = commonPrefix
        .replaceFirst(RegExp(r'[\s·-]+$'), '')
        .trim();
    return sharedMeaning.length > 2 ? sharedMeaning : summaries.first;
  }

  static String _timeBlockLabel(
    int startOffsetMinutes,
    int index,
    List<int> starts,
  ) {
    final minuteOfDay = startOffsetMinutes % 1440;
    final hour = minuteOfDay ~/ 60;
    final period = hour >= 5 && hour < 12
        ? 'Morning'
        : hour >= 12 && hour < 17
        ? 'Afternoon'
        : hour >= 17 && hour < 21
        ? 'Evening'
        : 'Night';
    final samePeriod = [
      for (final start in starts)
        if (_timeBlockPeriod(start) == period) start,
    ];
    final periodIndex = [
      for (final start in starts.take(index + 1))
        if (_timeBlockPeriod(start) == period) start,
    ].length;
    final disambiguator = samePeriod.length > 1 ? ' $periodIndex' : '';
    return '$period block$disambiguator';
  }

  static String _timeBlockPeriod(int startOffsetMinutes) {
    final hour = (startOffsetMinutes % 1440) ~/ 60;
    if (hour >= 5 && hour < 12) return 'Morning';
    if (hour >= 12 && hour < 17) return 'Afternoon';
    if (hour >= 17 && hour < 21) return 'Evening';
    return 'Night';
  }

  Widget _scheduleVariantDetails(
    BuildContext context,
    WorkCodeLegend definition,
    bool showDivider, {
    required bool use24Hour,
    required bool showAssignment,
  }) {
    final windows = [...definition.timeWindows]
      ..sort((left, right) => left.startMinute.compareTo(right.startMinute));
    final flights =
        definition.flightIds
            .map((flight) => flight.trim())
            .where((flight) => flight.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final details = _removeRepeatedWindowText(
      generalizeWorkDetails(definition.assignmentDetails.trim()),
      [
        for (final window in windows)
          [(window.startMinute, window.endMinute, window.endDayOffset)],
      ],
    );
    return Padding(
      padding: EdgeInsets.only(bottom: showDivider ? 12 : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showAssignment || definition.employer.trim().isNotEmpty)
            Text(
              definition.employer.trim().isEmpty
                  ? 'General schedule'
                  : definition.employer.trim(),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          if (windows.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              windows.length > 1
                  ? 'Split schedule · ${windows.length} time blocks'
                  : 'Shift time',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 4),
            for (var index = 0; index < windows.length; index++)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (windows.length > 1)
                      Text(
                        _timeBlockLabel(windows[index].startMinute, index, [
                          for (final window in windows) window.startMinute,
                        ]),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    Text(
                      _formatWorkWindow(context, windows[index], use24Hour),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
          ],
          if (_hasIncompleteLegacyRange(definition)) ...[
            const SizedBox(height: 6),
            Text(
              'One saved time is incomplete. Edit this code to add the missing time before using it in an import.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (showAssignment && details.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(details),
          ],
          if (flights.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Related references',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final flight in flights) Chip(label: Text(flight)),
              ],
            ),
          ],
          if (showDivider) const Divider(height: 20),
        ],
      ),
    );
  }

  static bool _hasIncompleteLegacyRange(WorkCodeLegend definition) =>
      definition.timeWindows.isEmpty &&
      ((definition.startMinute == null) != (definition.endMinute == null));

  static final _detailTimeRangePattern = RegExp(
    r'(?<![A-Z0-9])((?:\d{1,2}:[0-5]\d|\d{3,4})(?:\s*[AP]\.?M\.?)?)\s*[-–]\s*((?:\d{1,2}:[0-5]\d|\d{3,4})(?:\s*[AP]\.?M\.?)?)(?![A-Z0-9])',
    caseSensitive: false,
  );

  static String _removeRepeatedWindowText(
    String source,
    List<List<(int, int, int)>> patterns,
  ) {
    final matches = _detailTimeRangePattern.allMatches(source).toList();
    if (matches.isEmpty || patterns.isEmpty) return source.trim();

    final parsedRanges = <(int, int, int)>[];
    for (final match in matches) {
      final start = _parseDetailClock(match.group(1)!);
      final end = _parseDetailClock(match.group(2)!);
      if (start == null || end == null || start == end) return source.trim();
      parsedRanges.add((start, end, end <= start ? 1 : 0));
    }
    final knownWindows = patterns.expand((pattern) => pattern).toSet();
    final repeatsKnownWindows = parsedRanges.every(knownWindows.contains);
    if (!repeatsKnownWindows) return source.trim();

    var result = source;
    for (final match in matches.reversed) {
      result = result.replaceRange(match.start, match.end, ' ');
    }
    return result
        .replaceAll(RegExp(r'\b(?:and|or)\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'[\s,;:·|/–-]+'), ' ')
        .trim();
  }

  static int? _parseDetailClock(String raw) {
    final match = RegExp(
      r'^(?:(\d{1,2}):([0-5]\d)|(\d{3,4}))(?:\s*([AP])\.?M\.?)?$',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    if (match == null) return null;
    final colonHour = match.group(1);
    final colonMinute = match.group(2);
    final compact = match.group(3);
    var hour = colonHour != null
        ? int.parse(colonHour)
        : int.parse(compact!.substring(0, compact.length - 2));
    final minute = colonMinute != null
        ? int.parse(colonMinute)
        : int.parse(compact!.substring(compact.length - 2));
    final meridiem = match.group(4)?.toUpperCase();
    if (meridiem != null) {
      if (hour < 1 || hour > 12) return null;
      hour = (hour % 12) + (meridiem == 'P' ? 12 : 0);
    } else if (hour > 23) {
      return null;
    }
    return hour * 60 + minute;
  }

  Widget _emptyReferenceCard(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(StudyShiftSpacing.cardPadding),
      child: Column(
        children: [
          Icon(
            Icons.menu_book_outlined,
            size: 40,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text(
            'No shift codes yet',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          const Text(
            'Add a shift code to save typical shift times and optional work details.',
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _edit,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add first code'),
          ),
        ],
      ),
    ),
  );
}

Widget _observedPatternDetail(
  BuildContext context,
  _ObservedPatternEntry entry, {
  required bool use24Hour,
  required bool showDivider,
}) {
  final dates = _observedDatesLabel(context, entry.pattern.observedDateKeys);
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _observedPatternSummary(context, entry, 0, use24Hour: use24Hour),
        if (dates.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            dates,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        if (showDivider) const Divider(height: 18),
      ],
    ),
  );
}

String _observedDatesLabel(BuildContext context, Set<String> dateKeys) {
  final dates = <DateTime>[];
  for (final key in dateKeys) {
    final parts = key.split('-');
    if (parts.length != 3) continue;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) continue;
    dates.add(DateTime(year, month, day));
  }
  dates.sort();
  if (dates.isEmpty) return '';
  final labels = dates
      .map(MaterialLocalizations.of(context).formatMediumDate)
      .toList(growable: false);
  final joined = labels.length == 1
      ? labels.single
      : '${labels.take(labels.length - 1).join(', ')} and ${labels.last}';
  return 'Observed $joined';
}

Widget _observedPatternSummary(
  BuildContext context,
  _ObservedPatternEntry entry,
  int index, {
  bool showEmployer = true,
  required bool use24Hour,
}) {
  final theme = Theme.of(context);
  final pattern = entry.pattern;
  final totalMinutes = pattern.scheduledMinutes;
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  final duration = hours == 0
      ? '${minutes}m'
      : minutes == 0
      ? '${hours}h'
      : '${hours}h ${minutes}m';
  final starts = pattern.intervals
      .map((interval) => interval.startOffsetMinutes)
      .toList(growable: false);
  return Padding(
    padding: EdgeInsets.only(top: index == 0 ? 0 : 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${!showEmployer || entry.employer.isEmpty ? '' : '${entry.employer} · '}${pattern.patternLabel} · $duration',
          style: theme.textTheme.labelLarge,
        ),
        for (
          var blockIndex = 0;
          blockIndex < pattern.intervals.length;
          blockIndex++
        )
          Padding(
            padding: EdgeInsets.only(left: pattern.isSplit ? 8 : 0, top: 2),
            child: _DirectoryTimeRange(
              '${_formatPatternOffset(context, pattern.intervals[blockIndex].startOffsetMinutes, use24Hour: use24Hour)} – ${_formatPatternOffset(context, pattern.intervals[blockIndex].endOffsetMinutes, use24Hour: use24Hour)}',
              label: pattern.isSplit
                  ? _WorkCodeLegendPageState._timeBlockLabel(
                      starts[blockIndex], blockIndex, starts,
                    )
                  : null,
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    ),
  );
}

Widget _savedPatternSummary(
  BuildContext context,
  List<(int, int, int)> intervals,
  int index, {
  String? employer,
  required bool use24Hour,
}) {
  final theme = Theme.of(context);
  final minutes = intervals.fold<int>(0, (sum, item) {
    final start = item.$1;
    return sum + (item.$2 + item.$3 * 1440 - start);
  });
  final duration = minutes < 60
      ? '${minutes}m'
      : minutes % 60 == 0
      ? '${minutes ~/ 60}h'
      : '${minutes ~/ 60}h ${minutes % 60}m';
  final starts = intervals.map((interval) => interval.$1).toList();
  return Padding(
    padding: EdgeInsets.only(top: index == 0 ? 0 : 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${employer == null ? '' : '$employer · '}${intervals.length > 1 ? 'Split shift · ${intervals.length} blocks' : 'Shift'} · $duration',
          style: theme.textTheme.bodySmall,
        ),
        for (var blockIndex = 0; blockIndex < intervals.length; blockIndex++)
          Padding(
            padding: EdgeInsets.only(
              left: intervals.length > 1 ? 8 : 0,
              top: 2,
            ),
            child: _DirectoryTimeRange(
              _formatPatternInterval(
                context, intervals[blockIndex], use24Hour: use24Hour,
              ),
              label: intervals.length > 1
                  ? _WorkCodeLegendPageState._timeBlockLabel(
                      starts[blockIndex], blockIndex, starts,
                    )
                  : null,
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    ),
  );
}

class _ShiftRefreshReview extends ConsumerStatefulWidget {
  const _ShiftRefreshReview({required this.changes, required this.use24Hour});

  final List<ShiftRefresh> changes;
  final bool use24Hour;

  @override
  ConsumerState<_ShiftRefreshReview> createState() =>
      _ShiftRefreshReviewState();
}

class _ShiftRefreshReviewState extends ConsumerState<_ShiftRefreshReview> {
  final _selected = <String>{};
  late final List<List<ShiftRefresh>> _pairs;
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    final grouped = <String, List<ShiftRefresh>>{};
    for (final change in widget.changes) {
      grouped.putIfAbsent(change.groupKey, () => []).add(change);
    }
    _pairs = grouped.values.toList();
  }

  Future<void> _apply() async {
    if (_busy || _selected.isEmpty) return;
    final changes = widget.changes
        .where((change) => _selected.contains(change.groupKey))
        .toList();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Update saved details?'),
        content: Text(
          'Update the titles and details of ${changes.length} selected records. '
          'Hours, dates and linked work stay unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Update details'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true || _busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(scheduleRepositoryProvider).applyShiftRefresh(changes);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        leading: CloseButton(
          onPressed: _busy ? () {} : () => Navigator.pop(context),
        ),
        title: const Text('Split shifts'),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
                itemCount: _pairs.length + 1,
                itemBuilder: (context, index) => index == 0
                    ? const Text(
                        'Choose which older shifts to update. Each pair stays as two records with the same hours.',
                      )
                    : _pair(_pairs[index - 1]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
              child: _failed
                  ? Semantics(
                      liveRegion: true,
                      child: const Text(
                        'Could not update the shifts. Close this review and reopen it to check the latest details.',
                      ),
                    )
                  : FilledButton(
                      onPressed: _busy || _selected.isEmpty ? null : _apply,
                      child: Text(
                        _busy
                            ? 'Updating…'
                            : 'Update selected (${_selected.length})',
                      ),
                    ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _pair(List<ShiftRefresh> changes) {
    final first = changes.first;
    final day = MaterialLocalizations.of(context)
        .formatFullDate(first.before.startDate.toDateTime());
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: StudyShiftSpacing.x3),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(StudyShiftSpacing.cardPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: StudyShiftSpacing.x2,
            children: [
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(day),
                subtitle: Text(first.reason),
                value: _selected.contains(first.groupKey),
                onChanged: _busy || _failed
                    ? null
                    : (checked) => setState(() {
                        if (checked == true) {
                          _selected.add(first.groupKey);
                        } else {
                          _selected.remove(first.groupKey);
                        }
                      }),
              ),
              for (final change in changes) ...[
                const Divider(),
                for (final interval in change.before.intervals)
                  Text(
                    formatInterval(interval, use24Hour: widget.use24Hour),
                    style: text.titleMedium,
                  ),
                for (final (heading, item) in [
                  ('Current', change.before),
                  ('Proposed', change.after),
                ]) ...[
                  Text(heading, style: text.labelLarge),
                  Text(item.title),
                  Text(
                    item.codeMeaning?.trim().isNotEmpty == true
                        ? item.codeMeaning!
                        : 'No saved details',
                    style: text.bodySmall,
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DirectoryTimeRange extends StatelessWidget {
  const _DirectoryTimeRange(this.range, {this.label, this.style});

  final String range;
  final String? label;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    // Wrap before the complete range first. If even that cannot fit, move
    // the end time as a unit instead of stranding AM or PM on a line.
    return Semantics(
      excludeSemantics: true,
      label: label == null ? range : '$label: $range',
      child: Wrap(
        spacing: 4,
        children: [
          if (label != null) Text('$label:', style: style),
          LayoutBuilder(
            builder: (context, constraints) {
              final painter = TextPainter(
                text: TextSpan(
                  text: range,
                  style: DefaultTextStyle.of(context).style.merge(style),
                ),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
              )..layout();
              final fits = painter.width <= constraints.maxWidth;
              painter.dispose();
              return Text(
                fits ? range : range.replaceFirst(' – ', '\n– '),
                style: style,
              );
            },
          ),
        ],
      ),
    );
  }
}

String _formatPatternInterval(
  BuildContext context,
  (int, int, int) interval, {
  required bool use24Hour,
}) {
  final endOffset = interval.$3 * 1440 + interval.$2;
  return '${_formatPatternOffset(context, interval.$1, use24Hour: use24Hour)} – ${_formatPatternOffset(context, endOffset, use24Hour: use24Hour)}';
}

String _formatPatternOffset(
  BuildContext context,
  int offsetMinutes, {
  required bool use24Hour,
}) {
  final dayOffset = offsetMinutes ~/ 1440;
  final minutesOfDay = offsetMinutes % 1440;
  final time = MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay(hour: minutesOfDay ~/ 60, minute: minutesOfDay % 60),
    alwaysUse24HourFormat: use24Hour,
  );
  if (dayOffset == 0) return time;
  return '$time (+$dayOffset ${dayOffset == 1 ? 'day' : 'days'})';
}

class _CodeCardData {
  _CodeCardData(this.code);

  final String code;
  final definitions = <WorkCodeLegend>[];
  final employerNames = <String>{};
  final details = <String>{};
  final timePatterns = <List<(int, int, int)>>[];
  final savedPatterns = <_SavedPatternEntry>[];
  final observedPatterns = <_ObservedPatternEntry>[];
  final unclassifiedWindows = <UnclassifiedWorkCodeWindow>[];
  final patternEmployers = <String, Set<String>>{};
  final windows = <(String, String), int>{};
  final flightIds = <String>{};
  bool requiresPatternReview = false;

  String? get employerName =>
      employerNames.length == 1 ? employerNames.single : null;

  List<WorkCodeLegend> get sortedDefinitions {
    final result = definitions.toList()
      ..sort((left, right) {
        final byEmployer = left.employer.toLowerCase().compareTo(
          right.employer.toLowerCase(),
        );
        if (byEmployer != 0) return byEmployer;
        int firstStartMinute(WorkCodeLegend definition) {
          final starts = definition.timeWindows
              .map((window) => window.startMinute)
              .toList();
          if (starts.isEmpty) return 24 * 60;
          starts.sort();
          return starts.first;
        }

        final byStart = firstStartMinute(left)
            .compareTo(firstStartMinute(right));
        if (byStart != 0) return byStart;
        final byDetails = left.assignmentDetails.toLowerCase().compareTo(
          right.assignmentDetails.toLowerCase(),
        );
        return byDetails != 0 ? byDetails : left.id.compareTo(right.id);
      });
    return result;
  }

  int get patternCount =>
      definitions.length > 1 ? definitions.length : sortedTimePatterns.length;

  void addTimePattern(
    List<(int, int, int)> pattern, {
    required String employer,
    String? definitionId,
  }) {
    final ordered = [...pattern]
      ..sort((left, right) {
        final start = left.$1.compareTo(right.$1);
        if (start != 0) return start;
        final endDay = left.$3.compareTo(right.$3);
        return endDay != 0 ? endDay : left.$2.compareTo(right.$2);
      });
    final key = _timePatternKey(ordered);
    if (!timePatterns.any((existing) => _timePatternKey(existing) == key)) {
      timePatterns.add(List.unmodifiable(ordered));
    }
    final normalizedEmployer = employer.trim();
    if (definitionId != null && ordered.isNotEmpty) {
      final scopedKey =
          '${normalizedEmployer.toLowerCase()}\u0000$definitionId\u0000$key';
      if (!savedPatterns.any((entry) => entry.scopeKey == scopedKey)) {
        savedPatterns.add(
          _SavedPatternEntry(
            scopeKey: scopedKey,
            employer: normalizedEmployer,
            intervals: List.unmodifiable(ordered),
          ),
        );
      }
    }
    if (normalizedEmployer.isNotEmpty) {
      patternEmployers
          .putIfAbsent(key, () => <String>{})
          .add(normalizedEmployer);
    }
  }

  void addObservedPattern(String employer, ObservedPatternView pattern) {
    final normalizedEmployer = employer.trim().toLowerCase();
    final existingIndex = observedPatterns.indexWhere(
      (entry) =>
          entry.employer.trim().toLowerCase() == normalizedEmployer &&
          entry.pattern.intervalSignature == pattern.intervalSignature,
    );
    if (existingIndex < 0) {
      observedPatterns.add(_ObservedPatternEntry(employer, pattern));
      return;
    }
    final existing = observedPatterns[existingIndex];
    observedPatterns[existingIndex] = _ObservedPatternEntry(
      existing.employer,
      ObservedPatternView(
        intervals: existing.pattern.intervals,
        observedDateKeys: {
          ...existing.pattern.observedDateKeys,
          ...pattern.observedDateKeys,
        },
      ),
    );
  }

  List<_ObservedPatternEntry> get sortedObservedPatterns {
    final result = observedPatterns.toList()
      ..sort((left, right) {
        final byStart = left.pattern.intervals.first.startOffsetMinutes
            .compareTo(right.pattern.intervals.first.startOffsetMinutes);
        if (byStart != 0) return byStart;
        final byPattern = left.pattern.intervalSignature.compareTo(
          right.pattern.intervalSignature,
        );
        if (byPattern != 0) return byPattern;
        return left.employer.toLowerCase().compareTo(
          right.employer.toLowerCase(),
        );
      });
    return result;
  }

  String patternEmployerLabel(List<(int, int, int)> pattern) {
    final employers = patternEmployers[_timePatternKey(pattern)]?.toList()
      ?..sort();
    return employers == null || employers.isEmpty
        ? ''
        : '${employers.join(', ')} · ';
  }

  List<List<(int, int, int)>> get sortedTimePatterns {
    final result = timePatterns.toList()
      ..sort((left, right) {
        if (left.isEmpty) return right.isEmpty ? 0 : 1;
        if (right.isEmpty) return -1;
        final day = left.first.$3.compareTo(right.first.$3);
        return day != 0 ? day : left.first.$1.compareTo(right.first.$1);
      });
    return result;
  }

  List<_SavedPatternEntry> get sortedSavedPatterns {
    final result = savedPatterns.toList()
      ..sort((left, right) {
        final byEmployer = left.employer.toLowerCase().compareTo(
          right.employer.toLowerCase(),
        );
        if (byEmployer != 0) return byEmployer;
        final byStart = left.intervals.first.$1.compareTo(
          right.intervals.first.$1,
        );
        return byStart != 0 ? byStart : left.scopeKey.compareTo(right.scopeKey);
      });
    return result;
  }

  String _timePatternKey(List<(int, int, int)> pattern) =>
      pattern.map((interval) => interval.toString()).join('|');

  List<({String label, String employerName, int startMinute})>
  get sortedWindows {
    final result = [
      for (final entry in windows.entries)
        (
          label: entry.key.$2,
          employerName: entry.key.$1,
          startMinute: entry.value,
        ),
    ];
    result.sort((a, b) {
      final byStart = a.startMinute.compareTo(b.startMinute);
      if (byStart != 0) return byStart;
      final byLabel = a.label.compareTo(b.label);
      return byLabel != 0 ? byLabel : a.employerName.compareTo(b.employerName);
    });
    return result;
  }

  void addWindow(String label, int startMinute, {String? employer}) {
    final key = ((employer ?? '').trim(), label);
    final previous = windows[key];
    if (previous == null || startMinute < previous) {
      windows[key] = startMinute;
    }
  }
}

class _ObservedPatternEntry {
  const _ObservedPatternEntry(this.employer, this.pattern);

  final String employer;
  final ObservedPatternView pattern;
}

class _SavedPatternEntry {
  const _SavedPatternEntry({
    required this.scopeKey,
    required this.employer,
    required this.intervals,
  });

  final String scopeKey;
  final String employer;
  final List<(int, int, int)> intervals;
}

class WorkCodeLegendEditorDialog extends ConsumerStatefulWidget {
  const WorkCodeLegendEditorDialog({
    super.key,
    this.current,
    this.suggestion,
    this.defaultEmployer,
    this.persistOnSave = true,
    this.rosterDateLabel,
  });

  final WorkCodeLegend? current;
  final WorkCodeLegend? suggestion;
  final String? defaultEmployer;
  final bool persistOnSave;
  final String? rosterDateLabel;

  @override
  ConsumerState<WorkCodeLegendEditorDialog> createState() =>
      _WorkCodeLegendEditorDialogState();
}

class _WorkCodeLegendEditorDialogState
    extends ConsumerState<WorkCodeLegendEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  WorkCodeLegend? get _initial => widget.current ?? widget.suggestion;
  late final _code = TextEditingController(text: _initial?.code ?? '');
  late final _employer = TextEditingController(
    text: _initial?.employer ?? widget.defaultEmployer ?? '',
  );
  late final _meaning = TextEditingController(
    text: generalizeWorkDetails(_initial?.assignmentDetails ?? ''),
  );
  late final _flightIds = TextEditingController(
    text: _initial?.flightIds.join(', ') ?? '',
  );
  late OperationalRole? _role = _initial?.assignmentRole?.role;
  late String _roleTitle = _initial?.assignmentRole?.title ?? '';
  late String _reportsTo = _initial?.assignmentRole?.reportsTo ?? '';
  late String _team = _initial?.assignmentRole?.team ?? '';
  late String _referenceType = _initial?.assignmentRole?.referenceType ?? '';
  late bool _confirmedReferences =
      _initial?.assignmentRole?.explicitAssignments ?? false;
  CivilDate? _effectiveStartDate;
  CivilDate? _effectiveEndDate;
  late final List<TimeOfDay?> _starts = _initial?.timeWindows.isNotEmpty == true
      ? _initial!.timeWindows
            .map((window) => _toTime(window.startMinute))
            .toList()
      : [_toTime(_initial?.startMinute)];
  late final List<TimeOfDay?> _ends = _initial?.timeWindows.isNotEmpty == true
      ? _initial!.timeWindows
            .map((window) => _toTime(window.endMinute))
            .toList()
      : [_toTime(_initial?.endMinute)];
  late final List<int> _endDayOffsets = _initial?.timeWindows.isNotEmpty == true
      ? _initial!.timeWindows.map((window) => window.endDayOffset).toList()
      : [0];
  String? _error;

  @override
  void initState() {
    super.initState();
    _effectiveStartDate = _initial?.effectiveStartDate;
    _effectiveEndDate = _initial?.effectiveEndDate;
  }

  @override
  void dispose() {
    _code.dispose();
    _employer.dispose();
    _meaning.dispose();
    _flightIds.dispose();
    super.dispose();
  }

  Future<void> _chooseAssignmentDates() async {
    final first = _effectiveStartDate;
    final last = _effectiveEndDate;
    final range = await showDateRangePicker(
      context: context,
      helpText: 'Dates for this shift code',
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
      initialDateRange: first == null || last == null
          ? null
          : DateTimeRange(start: first.toDateTime(), end: last.toDateTime()),
    );
    if (!mounted || range == null) return;
    setState(() {
      _effectiveStartDate = CivilDate.fromDateTime(range.start);
      _effectiveEndDate = CivilDate.fromDateTime(range.end);
      _error = null;
    });
  }

  Widget _roleField(String label, String value, ValueChanged<String> update) =>
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: TextFormField(
          initialValue: value,
          onChanged: update,
          decoration: InputDecoration(labelText: label),
        ),
      );

  Widget _roleOptions() => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: const Text('Role and assignments'),
    subtitle: Text(_role?.label ?? 'Optional for each employer'),
    children: [
      DropdownButtonFormField<OperationalRole>(
        initialValue: _role,
        isExpanded: true,
        itemHeight: null,
        decoration: const InputDecoration(labelText: 'Role on this shift'),
        items: [
          for (final role in OperationalRole.values)
            DropdownMenuItem(value: role, child: Text(role.label)),
        ],
        onChanged: (value) => setState(() => _role = value),
      ),
      if (_role != null) ...[
        _roleField('Job title', _roleTitle, (v) => _roleTitle = v),
        _roleField('Reports to (role)', _reportsTo, (v) => _reportsTo = v),
        _roleField('Team or shared function', _team, (v) => _team = v),
        _roleField('Reference type', _referenceType, (v) => _referenceType = v),
        if (widget.persistOnSave ||
            (_effectiveStartDate != null && _effectiveEndDate != null))
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Confirm assigned references'),
            subtitle: const Text(
              'Select only if the references above identify actual assignments for these dates.',
            ),
            value: _confirmedReferences,
            onChanged: (value) =>
                setState(() => _confirmedReferences = value == true),
          )
        else
          const Text(
            'Confirm roster dates before using references as assignments.',
          ),
        if (_confirmedReferences ||
            _effectiveStartDate != null ||
            _effectiveEndDate != null)
          OutlinedButton(
            onPressed: widget.persistOnSave ? _chooseAssignmentDates : null,
            child: Text(
              _effectiveStartDate == null || _effectiveEndDate == null
                  ? 'Choose dates for this code'
                  : 'Code dates · $_effectiveStartDate – $_effectiveEndDate',
            ),
          ),
        TextButton(
          onPressed: () => setState(() {
            _role = null;
            _roleTitle = _reportsTo = _team = _referenceType = '';
            _confirmedReferences = false;
          }),
          child: const Text('Remove role'),
        ),
      ],
    ],
  );

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (List.generate(
      _starts.length,
      (index) => index,
    ).any((index) => (_starts[index] == null) != (_ends[index] == null))) {
      setState(
        () => _error =
            'Choose both times for each interval, or clear the window.',
      );
      return;
    }
    final windows = [
      for (var index = 0; index < _starts.length; index++)
        if (_starts[index] != null && _ends[index] != null)
          WorkCodeTimeWindow(
            startMinute: _starts[index]!.hour * 60 + _starts[index]!.minute,
            endMinute: _ends[index]!.hour * 60 + _ends[index]!.minute,
            endDayOffset: _endDayOffsets[index],
          ),
    ];
    if (windows.any((window) => !window.isValid)) {
      setState(() => _error = 'Each interval must end after its start.');
      return;
    }
    if (_effectiveStartDate != null &&
        _effectiveEndDate != null &&
        _effectiveStartDate!.compareTo(_effectiveEndDate!) > 0) {
      setState(() => _error = 'The effective end date must follow the start.');
      return;
    }
    if (windows.isEmpty && widget.rosterDateLabel != null) {
      setState(() => _error = 'Choose the start and end time for this shift.');
      return;
    }
    if (!widget.persistOnSave &&
        windows.isEmpty &&
        nonTimedRosterCategory(
              WorkCodeLegend(
                id: widget.suggestion?.id ?? 'review',
                code: _code.text,
                assignmentDetails: _meaning.text,
              ),
            ) ==
            null) {
      setState(
        () => _error = 'Add working times.',
      );
      return;
    }
    if (windows.isEmpty && _meaning.text.trim().isEmpty) {
      setState(
        () => _error = 'Add work details or enter a typical shift time.',
      );
      return;
    }
    final definition = WorkCodeLegend(
      id:
          widget.current?.id ??
          widget.suggestion?.id ??
          'legend-${DateTime.now().microsecondsSinceEpoch}',
      employer: _employer.text,
      code: _code.text,
      assignmentDetails: _meaning.text,
      assignmentRole: _role == null
          ? null
          : AssignmentRole(
              role: _role!,
              title: _roleTitle.trim(),
              reportsTo: _reportsTo.trim(),
              team: _team.trim(),
              referenceType: _referenceType.trim(),
              explicitAssignments: _confirmedReferences,
            ),
      timeWindows: windows,
      effectiveStartDate: _effectiveStartDate,
      effectiveEndDate: _effectiveEndDate,
      flightIds: _flightIds.text
          .split(',')
          .map((flight) => flight.trim())
          .where((flight) => flight.isNotEmpty)
          .toSet()
          .toList(),
    );
    try {
      definition.validateAssignmentRole();
      if (_initial?.assignmentRole != null &&
          _role != null &&
          (_initial!.employer.trim() != _employer.text.trim() ||
              _initial!.code.trim() != _code.text.trim())) {
        throw const FormatException(
          'Remove the role before changing its employer or code.',
        );
      }
      if (widget.persistOnSave) {
        await ref.read(workCodeLegendRepositoryProvider).save(definition);
      }
      if (mounted) Navigator.pop(context, definition);
    } catch (exception) {
      if (!mounted) return;
      setState(
        () =>
            _error = exception.toString().replaceFirst('FormatException: ', ''),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.rosterDateLabel != null
          ? 'Shift times for ${widget.rosterDateLabel}'
          : !widget.persistOnSave && widget.suggestion != null
          ? 'Review shift code'
          : widget.current == null
          ? 'Add shift code'
          : 'Edit shift code',
    ),
    content: Form(
      key: _formKey,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _code,
              readOnly: widget.rosterDateLabel != null,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Shift code'),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter a code.'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _employer,
              decoration: const InputDecoration(
                labelText: 'Employer (optional)',
                helperText: 'Required for roles and shared assignments.',
                helperMaxLines: 2,
              ),
            ),
            const SizedBox(height: 12),
            if (_initial != null &&
                _initial!.timeWindows.isEmpty &&
                ((_initial!.startMinute == null) !=
                    (_initial!.endMinute == null))) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'One saved time is incomplete. Add the missing time before using this code in an import, or clear the saved time.',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: Theme.of(context).colorScheme.error),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Typical shift times',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            const SizedBox(height: 4),
            for (var index = 0; index < _starts.length; index++) ...[
              Card(
                margin: const EdgeInsets.only(top: 6),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('Interval ${index + 1}')),
                          if (_starts.length > 1)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Remove interval ${index + 1}',
                              onPressed: () => setState(() {
                                _starts.removeAt(index);
                                _ends.removeAt(index);
                                _endDayOffsets.removeAt(index);
                              }),
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                          if (_starts.length == 1 &&
                              (_starts[index] != null || _ends[index] != null))
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Clear code times',
                              onPressed: () => setState(() {
                                _starts[index] = null;
                                _ends[index] = null;
                                _endDayOffsets[index] = 0;
                              }),
                              icon: const Icon(Icons.close_rounded),
                            ),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  _pickTime(index: index, start: true),
                              icon: const Icon(Icons.schedule_rounded),
                              label: Text(
                                _timeLabel(context, _starts[index], 'Starts'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  _pickTime(index: index, start: false),
                              icon: const Icon(Icons.schedule_rounded),
                              label: Text(
                                _timeLabel(context, _ends[index], 'Ends'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (_starts.length < 2)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    _starts.add(null);
                    _ends.add(null);
                    _endDayOffsets.add(0);
                  }),
                  icon: const Icon(Icons.add),
                  label: const Text('Add split interval'),
                ),
              ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _meaning,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Work details (optional)',
                hintText: 'Tasks, team, location, or assignments',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _flightIds,
              onChanged: (_) {
                if (_confirmedReferences) {
                  setState(() => _confirmedReferences = false);
                }
              },
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'References (optional)',
                hintText: 'Team or route codes',
              ),
            ),
            if (_initial?.assignmentRole?.explicitAssignments == true &&
                !_confirmedReferences)
              Semantics(
                liveRegion: true,
                child: const Text(
                  'These references will be saved as examples only.',
                ),
              ),
            if (widget.rosterDateLabel == null) _roleOptions(),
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
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _save,
        child: Text(widget.persistOnSave ? 'Save shift code' : 'Use in import'),
      ),
    ],
  );

  Future<void> _pickTime({required int index, required bool start}) async {
    final selected = await showTimePicker(
      context: context,
      initialTime:
          (start ? _starts[index] : _ends[index]) ??
          TimeOfDay(hour: start ? 6 : 14, minute: 0),
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (start) {
        _starts[index] = selected;
      } else {
        _ends[index] = selected;
      }
      if (_starts[index] != null && _ends[index] != null) {
        _endDayOffsets[index] =
            _ends[index]!.hour * 60 + _ends[index]!.minute <=
                _starts[index]!.hour * 60 + _starts[index]!.minute
            ? 1
            : 0;
      }
      _error = null;
    });
  }

  static TimeOfDay? _toTime(int? minute) => minute == null
      ? null
      : TimeOfDay(hour: minute ~/ 60, minute: minute % 60);

  static String _timeLabel(
    BuildContext context,
    TimeOfDay? time,
    String empty,
  ) => time == null
      ? empty
      : MaterialLocalizations.of(context).formatTimeOfDay(time);
}

class _SupervisorProfileDialog extends ConsumerStatefulWidget {
  const _SupervisorProfileDialog({this.current});

  final SupervisorProfile? current;

  @override
  ConsumerState<_SupervisorProfileDialog> createState() =>
      _SupervisorProfileDialogState();
}

class _SupervisorProfileDialogState
    extends ConsumerState<_SupervisorProfileDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.current?.name ?? '');
  late final _phone = TextEditingController(text: widget.current?.phone ?? '');
  late final _notes = TextEditingController(text: widget.current?.notes ?? '');
  late SupervisorType _type = widget.current?.type ?? SupervisorType.permanent;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    try {
      await ref
          .read(supervisorRepositoryProvider)
          .save(
            SupervisorProfile(
              id:
                  widget.current?.id ??
                  'supervisor-${DateTime.now().microsecondsSinceEpoch}',
              name: _name.text,
              type: _type,
              phone: _phone.text,
              notes: _notes.text,
            ),
          );
      if (mounted) Navigator.pop(context);
    } catch (exception) {
      if (!mounted) return;
      setState(
        () =>
            _error = exception.toString().replaceFirst('FormatException: ', ''),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.current == null ? 'Add supervisor' : 'Edit supervisor'),
    content: Form(
      key: _formKey,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter a name.'
                  : null,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<SupervisorType>(
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Type'),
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
              onChanged: (value) {
                if (value != null) setState(() => _type = value);
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Phone or contact number (optional)',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _notes,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Notes (optional)'),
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
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save supervisor')),
    ],
  );
}
