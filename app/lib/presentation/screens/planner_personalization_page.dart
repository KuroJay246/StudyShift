import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../data/preferences_repository.dart';
import '../../domain/planner_personalization.dart';
import '../design/studyshift_spacing.dart';

class PlannerPersonalizationPage extends ConsumerStatefulWidget {
  const PlannerPersonalizationPage({super.key, required this.mode});

  final ScheduleMode mode;

  @override
  ConsumerState<PlannerPersonalizationPage> createState() =>
      _PlannerPersonalizationPageState();
}

class _PlannerPersonalizationPageState
    extends ConsumerState<PlannerPersonalizationPage> {
  static const _responsibilityChoices = [
    'Employee / team member',
    'Supervisor / team lead',
    'Manager / administrator',
    'Business owner',
    'Self-employed / independent',
    'Other / prefer not to say',
  ];

  TextEditingController? _workplace;
  TextEditingController? _industry;
  TextEditingController? _role;
  TextEditingController? _institution;
  TextEditingController? _program;
  TextEditingController? _courseEntry;
  PlannerPersonalizationPreferences? _initial;
  WorkScheduleStyle _scheduleStyle = WorkScheduleStyle.general;
  RosterCodeUsage _usesRosterCodes = RosterCodeUsage.notSure;
  StudyCourseTerm _courseTerm = StudyCourseTerm.course;
  StudyClassTerm _classTerm = StudyClassTerm.classSession;
  final Set<String> _responsibilities = {};
  final List<String> _courses = [];
  var _saving = false;
  var _clearedStaleSnackBars = false;
  String? _loadError;

  bool get _showWork =>
      widget.mode == ScheduleMode.workOnly ||
      widget.mode == ScheduleMode.workAndSchool;
  bool get _showStudy =>
      widget.mode == ScheduleMode.schoolOnly ||
      widget.mode == ScheduleMode.workAndSchool;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_clearedStaleSnackBars) return;
    _clearedStaleSnackBars = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger
        ?..removeCurrentSnackBar()
        ..clearSnackBars();
    });
  }

  Future<void> _load() async {
    try {
      final preferences = await ref.read(appPreferencesProvider.future);
      if (!mounted) return;
      final personalization = preferences.personalization;
      setState(() {
        _initial = personalization;
        _workplace = TextEditingController(
          text: personalization.work.workplace ?? '',
        );
        _industry = TextEditingController(
          text: personalization.work.industry ?? '',
        );
        _role = TextEditingController(
          text:
              personalization.work.jobTitle ??
              personalization.work.occupation ??
              '',
        );
        _institution = TextEditingController(
          text: personalization.study.institution ?? '',
        );
        _program = TextEditingController(
          text: personalization.study.program ?? '',
        );
        _courseEntry = TextEditingController();
        _scheduleStyle = personalization.work.scheduleStyle;
        _usesRosterCodes = personalization.work.usesRosterCodes;
        _courseTerm = personalization.study.courseTerm;
        _classTerm = personalization.study.classTerm;
        _responsibilities.addAll(personalization.work.responsibilities);
        _courses.addAll(personalization.study.courses);
      });
    } on Object {
      if (mounted) {
        setState(
          () => _loadError = 'Your planner details could not be loaded.',
        );
      }
    }
  }

  @override
  void dispose() {
    _workplace?.dispose();
    _industry?.dispose();
    _role?.dispose();
    _institution?.dispose();
    _program?.dispose();
    _courseEntry?.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final initial = _initial;
    final workplace = _workplace;
    final industry = _industry;
    final role = _role;
    final institution = _institution;
    final program = _program;
    if (initial == null ||
        workplace == null ||
        industry == null ||
        role == null ||
        institution == null ||
        program == null) {
      return;
    }
    // Save also accepts the last course when the user skips the add button.
    if (_showStudy) {
      final pending = _courseEntry?.text.trim() ?? '';
      if (pending.isNotEmpty && !_courses.contains(pending) && _courses.length >= 40) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Remove a course before adding another.')),
        );
        return;
      }
      _addCourse();
    }
    setState(() => _saving = true);
    try {
      final updated = PlannerPersonalizationPreferences(
        work: _showWork
            ? WorkProfilePreferences(
                workplace: workplace.text,
                industry: industry.text,
                occupation: role.text.trim().isEmpty
                    ? null
                    : initial.work.occupation,
                jobTitle: role.text,
                responsibilities: _responsibilities,
                scheduleStyle: _scheduleStyle,
                usesRosterCodes: _usesRosterCodes,
              )
            : initial.work,
        study: _showStudy
            ? StudyProfilePreferences(
                institution: institution.text,
                program: program.text,
                courses: _courses,
                courseTerm: _courseTerm,
                classTerm: _classTerm,
              )
            : initial.study,
      );
      await ref
          .read(preferencesRepositoryProvider)
          .setPlannerPersonalization(updated);
      ref.invalidate(appPreferencesProvider);
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Planner details saved'),
          duration: Duration(milliseconds: 1400),
        ),
      );
    } on ArgumentError catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message?.toString() ?? 'Check your details.'),
        ),
      );
    } on Object {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Planner details could not be saved.')),
      );
    }
  }

  void _addCourse() {
    final value = _courseEntry?.text.trim() ?? '';
    if (value.isEmpty || _courses.contains(value) || _courses.length >= 40) {
      return;
    }
    setState(() {
      _courses.add(value);
      _courseEntry!.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Personalize your planner')),
        body: Center(child: Text(_loadError!)),
      );
    }
    if (_initial == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Personalize your planner')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Personalize your planner')),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(
          StudyShiftSpacing.pageMargin,
          8,
          StudyShiftSpacing.pageMargin,
          StudyShiftSpacing.pageMargin,
        ),
        child: FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save changes'),
        ),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              StudyShiftSpacing.pageMargin,
              StudyShiftSpacing.pageMargin,
              StudyShiftSpacing.pageMargin,
              StudyShiftSpacing.x4,
            ),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(StudyShiftSpacing.cardPadding),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.tune_rounded,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Optional profile details',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Optional details that personalize your work and study schedule.',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_showWork) ...[
                const SizedBox(height: 24),
                _sectionTitle(context, 'Work'),
                const SizedBox(height: 4),
                Text(
                  'Add your workplace and role. You can leave any field blank.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                _profileCard(
                  children: [
                    _textField(
                      key: const ValueKey('workplace'),
                      controller: _workplace!,
                      label: 'Workplace or employer',
                      hint: 'e.g., City Hospital',
                    ),
                    const SizedBox(height: 12),
                    _textField(
                      key: const ValueKey('work-industry'),
                      controller: _industry!,
                      label: 'Industry (optional)',
                      hint: 'e.g., Healthcare',
                    ),
                    const SizedBox(height: 12),
                    _textField(
                      key: const ValueKey('work-role'),
                      controller: _role!,
                      label: 'Your role (optional)',
                      hint: 'e.g., Shift supervisor',
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Responsibilities',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      children: [
                        for (final choice in _responsibilityChoices)
                          FilterChip(
                            label: Text(choice),
                            selected: _responsibilities.contains(choice),
                            onSelected: (selected) => setState(() {
                              if (selected) {
                                if (_responsibilities.length < 20) {
                                  _responsibilities.add(choice);
                                }
                              } else {
                                _responsibilities.remove(choice);
                              }
                            }),
                          ),
                        for (final custom in _responsibilities.difference(
                          _responsibilityChoices.toSet(),
                        ))
                          InputChip(
                            label: Text(custom),
                            onDeleted: () => setState(
                              () => _responsibilities.remove(custom),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<WorkScheduleStyle>(
                      key: const ValueKey('work-schedule-style'),
                      initialValue: _scheduleStyle,
                      decoration: const InputDecoration(
                        labelText: 'Schedule style',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: WorkScheduleStyle.shiftBased,
                          child: Text('Shift or roster based'),
                        ),
                        DropdownMenuItem(
                          value: WorkScheduleStyle.regularHours,
                          child: Text('Regular hours'),
                        ),
                        DropdownMenuItem(
                          value: WorkScheduleStyle.flexibleHours,
                          child: Text('Flexible hours'),
                        ),
                        DropdownMenuItem(
                          value: WorkScheduleStyle.general,
                          child: Text('Not sure / decide later'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _scheduleStyle = value);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<RosterCodeUsage>(
                      key: const ValueKey('roster-code-usage'),
                      initialValue: _usesRosterCodes,
                      decoration: const InputDecoration(
                        labelText: 'Does your work use schedule codes?',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: RosterCodeUsage.yes,
                          child: Text('Yes'),
                        ),
                        DropdownMenuItem(
                          value: RosterCodeUsage.no,
                          child: Text('No'),
                        ),
                        DropdownMenuItem(
                          value: RosterCodeUsage.notSure,
                          child: Text('Not sure / decide later'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _usesRosterCodes = value);
                        }
                      },
                    ),
                  ],
                ),
              ],
              if (_showStudy) ...[
                const SizedBox(height: 24),
                _sectionTitle(context, 'Study'),
                const SizedBox(height: 4),
                Text(
                  'Add your school and program, then choose the terms used in your schedule.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                _profileCard(
                  children: [
                    _textField(
                      key: const ValueKey('study-institution'),
                      controller: _institution!,
                      label: 'School or institution',
                      hint: 'e.g., Northshore College',
                    ),
                    const SizedBox(height: 12),
                    _textField(
                      key: const ValueKey('study-program'),
                      controller: _program!,
                      label: 'Program (optional)',
                      hint: 'e.g., Nursing',
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<StudyCourseTerm>(
                      key: const ValueKey('study-course-term'),
                      initialValue: _courseTerm,
                      decoration: const InputDecoration(
                        labelText: 'Course term',
                        helperText: 'Choose the word used for course entries.',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: StudyCourseTerm.course,
                          child: Text('Courses'),
                        ),
                        DropdownMenuItem(
                          value: StudyCourseTerm.subject,
                          child: Text('Subjects'),
                        ),
                        DropdownMenuItem(
                          value: StudyCourseTerm.module,
                          child: Text('Modules'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _courseTerm = value);
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<StudyClassTerm>(
                      key: const ValueKey('study-class-term'),
                      initialValue: _classTerm,
                      decoration: const InputDecoration(
                        labelText: 'Class term',
                        helperText: 'Choose the word used for class meetings.',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: StudyClassTerm.classSession,
                          child: Text('Classes'),
                        ),
                        DropdownMenuItem(
                          value: StudyClassTerm.lesson,
                          child: Text('Lessons'),
                        ),
                        DropdownMenuItem(
                          value: StudyClassTerm.lecture,
                          child: Text('Lectures'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _classTerm = value);
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('course-entry'),
                            controller: _courseEntry,
                            maxLength: 80,
                            decoration: const InputDecoration(
                              labelText: 'Course or subject',
                              hintText: 'e.g., Biology 101',
                              counterText: '',
                            ),
                            onSubmitted: (_) => _addCourse(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          tooltip: 'Add course',
                          onPressed: _courses.length < 40 ? _addCourse : null,
                          icon: const Icon(Icons.add_rounded),
                        ),
                      ],
                    ),
                    if (_courses.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final course in _courses)
                            InputChip(
                              label: Text(course),
                              onDeleted: () =>
                                  setState(() => _courses.remove(course)),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      'Saved for quick entry; this does not add a class to your schedule.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _profileCard({required List<Widget> children}) => Card(
    child: Padding(
      padding: const EdgeInsets.all(StudyShiftSpacing.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    ),
  );

  Widget _sectionTitle(BuildContext context, String title) => Text(
    title,
    style: Theme.of(context).textTheme.titleLarge
        ?.copyWith(fontWeight: FontWeight.w700),
  );

  Widget _textField({
    required Key key,
    required TextEditingController controller,
    required String label,
    required String hint,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 6),
      Semantics(
        label: label,
        textField: true,
        child: TextFormField(
          key: key,
          controller: controller,
          maxLength: 120,
          decoration: InputDecoration(hintText: hint, counterText: ''),
        ),
      ),
    ],
  );
}
