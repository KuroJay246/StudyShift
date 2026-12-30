import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../domain/schedule.dart';
import '../../domain/work_occurrence_coworkers.dart';
import '../schedule_format.dart';
import '../widgets/roster_team.dart';
import '../widgets/schedule_details_sheet.dart';
import '../widgets/schedule_event_tile.dart';

enum _SearchScope { all, work, school, personal }

class ScheduleSearchPage extends ConsumerStatefulWidget {
  const ScheduleSearchPage({super.key});

  @override
  ConsumerState<ScheduleSearchPage> createState() => _ScheduleSearchPageState();
}

class _ScheduleSearchPageState extends ConsumerState<ScheduleSearchPage> {
  final _query = TextEditingController();
  _SearchScope _scope = _SearchScope.all;
  String? _selectedCode;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preferences = ref.watch(appPreferencesProvider).value;
    final items = ref.watch(scheduleItemsProvider);
    final occurrenceCoworkers = ref
        .watch(workOccurrenceCoworkersProvider)
        .asData
        ?.value;
    final use24Hour = preferenceUses24Hour(preferences, context);
    return Scaffold(
      appBar: AppBar(title: const Text('Find an event')),
      body: items.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Your schedule could not be loaded.'),
              TextButton(
                onPressed: () => ref.invalidate(scheduleItemsProvider),
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
        data: (allItems) {
          final shiftCodes =
              allItems
                  .where((item) => item.kind == ScheduleKind.work)
                  .map((item) => item.code?.trim() ?? '')
                  .where((code) => code.isNotEmpty)
                  .toSet()
                  .toList()
                ..sort();
          final normalizedQuery = _query.text.trim().toLowerCase();
          final linksByShift = <String, List<WorkOccurrenceCoworkers>>{};
          String? codeSuggestion;
          if (normalizedQuery.isNotEmpty) {
            for (final link
                in occurrenceCoworkers ?? const <WorkOccurrenceCoworkers>[]) {
              linksByShift.putIfAbsent(link.shiftItemId, () => []).add(link);
            }
            for (final code in shiftCodes) {
              if (code.toLowerCase() == normalizedQuery) {
                codeSuggestion = code;
                break;
              }
            }
          }
          final matches =
              allItems
                  .where(
                    (item) => _matches(
                      item,
                      occurrenceCoworkers == null
                          ? null
                          : linksByShift[item.id] ?? const [],
                    ),
                  )
                  .toList()
                ..sort((a, b) {
                  final dateOrder = a.startDate.compareTo(b.startDate);
                  return dateOrder == 0
                      ? a.title.compareTo(b.title)
                      : dateOrder;
                });
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              TextField(
                controller: _query,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Search your schedule',
                  hintText: 'Title, code, coworker, note or date',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            _query.clear();
                            setState(() {});
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final scope in _SearchScope.values) ...[
                      ChoiceChip(
                        label: Text(_scopeLabel(scope)),
                        selected: _scope == scope,
                        onSelected: (_) => setState(() => _scope = scope),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              if (_scope == _SearchScope.work && shiftCodes.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const ValueKey('workCodeFilter'),
                  initialValue: _selectedCode ?? '',
                  decoration: const InputDecoration(
                    labelText: 'Filter by shift code',
                    prefixIcon: Icon(Icons.filter_list_rounded),
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('All shift codes'),
                    ),
                    for (final code in shiftCodes)
                      DropdownMenuItem(value: code, child: Text(code)),
                  ],
                  onChanged: (value) => setState(() {
                    _selectedCode = value == null || value.isEmpty
                        ? null
                        : value;
                  }),
                ),
              ],
              const SizedBox(height: 12),
              if (matches.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 56),
                  child: Column(
                    children: [
                      Icon(
                        _query.text.isEmpty && _scope == _SearchScope.all
                            ? Icons.event_note_outlined
                            : Icons.search_off_rounded,
                        size: 34,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _query.text.isEmpty && _scope == _SearchScope.all
                            ? 'No saved events yet'
                            : 'No matching events',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _query.text.isEmpty && _scope == _SearchScope.all
                            ? 'Add a shift, class or plan to start your schedule.'
                            : 'Try another word or schedule category.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                )
              else ...[
                Text(
                  '${matches.length} ${matches.length == 1 ? 'event' : 'events'}',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                for (var index = 0; index < matches.length; index++) ...[
                  ScheduleEventTile(
                    item: matches[index],
                    use24Hour: use24Hour,
                    dateLabel: MaterialLocalizations.of(context)
                        .formatMediumDate(
                          DateTime(
                            matches[index].startDate.year,
                            matches[index].startDate.month,
                            matches[index].startDate.day,
                          ),
                        ),
                    staggerIndex: index,
                    onTap: () =>
                        showScheduleDetails(context, ref, matches[index]),
                  ),
                  if (index < matches.length - 1) const SizedBox(height: 10),
                ],
              ],
              if (matches.isEmpty && codeSuggestion != null) ...[
                const SizedBox(height: 8),
                Text(
                  '$codeSuggestion is a saved shift code. Use the code filter to find shifts.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),
                Center(
                  child: OutlinedButton.icon(
                    key: const ValueKey('find-code-filter-suggestion'),
                    onPressed: () => setState(() {
                      _scope = _SearchScope.work;
                      _selectedCode = codeSuggestion;
                      _query.clear();
                    }),
                    icon: const Icon(Icons.filter_list_rounded),
                    label: Text('Filter by $codeSuggestion'),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  bool _matches(
    ScheduleItem item,
    List<WorkOccurrenceCoworkers>? occurrenceCoworkers,
  ) {
    final inScope = switch (_scope) {
      _SearchScope.all => true,
      _SearchScope.work => item.kind == ScheduleKind.work,
      _SearchScope.school =>
        item.kind == ScheduleKind.classSession ||
            item.kind == ScheduleKind.deadline,
      _SearchScope.personal => item.kind == ScheduleKind.personal,
    };
    if (!inScope) return false;
    if (_scope == _SearchScope.work &&
        _selectedCode != null &&
        item.code?.trim() != _selectedCode) {
      return false;
    }
    final query = _query.text.trim().toLowerCase();
    if (query.isEmpty) return true;
    final code = item.code?.trim().toLowerCase() ?? '';
    final codeMeaning = item.codeMeaning?.toLowerCase() ?? '';
    final codeMatches = query.length >= 2 && code.startsWith(query);
    final codeMeaningMatches = query.length >= 3 && codeMeaning.contains(query);
    final fields = [
      item.title,
      item.employerName ?? '',
      item.departmentName ?? '',
      item.jobRole ?? '',
      item.supervisorName ?? '',
      if (occurrenceCoworkers != null)
        ...RosterTeam.searchNames(item, occurrenceCoworkers),
      item.location ?? '',
      item.notes ?? '',
      item.reportingInstruction ?? '',
      item.startDate.toString(),
      scheduleKindName(item.kind),
      if (item.workCategory != null) workCategoryName(item.workCategory!),
      if (item.deadlineType != null) deadlineTypeName(item.deadlineType!),
    ];
    return codeMatches ||
        codeMeaningMatches ||
        fields.any((value) => value.toLowerCase().contains(query));
  }

  String _scopeLabel(_SearchScope scope) => switch (scope) {
    _SearchScope.all => 'All',
    _SearchScope.work => 'Work',
    _SearchScope.school => 'School',
    _SearchScope.personal => 'Personal',
  };
}
