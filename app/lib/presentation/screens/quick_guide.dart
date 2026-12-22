import 'package:flutter/material.dart';

import '../../data/preferences_repository.dart';
import '../widgets/shift_brand_mark.dart';

class QuickGuide extends StatefulWidget {
  const QuickGuide({super.key, required this.mode, required this.onClose});

  final ScheduleMode mode;
  final VoidCallback onClose;

  @override
  State<QuickGuide> createState() => _QuickGuideState();
}

enum _PracticeShift { working, paused, finished }

class _QuickGuideState extends State<QuickGuide> {
  int _index = 0;

  bool _tried = false;
  _PracticeShift _shift = _PracticeShift.working;

  void _move(int delta) => setState(() {
    _tried = false;
    _shift = _PracticeShift.working;
    _index += delta;
  });

  void _back() {
    if (_index == 0) {
      widget.onClose();
    } else {
      _move(-1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final steps = [
      (
        Icons.today_outlined,
        'Today',
        'Next event',
        'Study session   16:00 - 17:00',
        'Welcome to StudyShift',
        'Take a quick look around in under a minute. Today shows what comes next. You can turn on weather in Settings.',
      ),
      (
        Icons.calendar_month_outlined,
        'Calendar',
        'Add an entry',
        'Choose a shift, class or event.',
        'Plan a day',
        'Choose a date in Calendar and tap + to add an entry. Tap a saved entry to see its details.',
      ),
      if (widget.mode == ScheduleMode.workOnly ||
          widget.mode == ScheduleMode.workAndSchool)
        (
          Icons.work_outline,
          'Work   /   09:00 - 17:00',
          'Start shift',
          'Working',
          'Track your shifts',
          'Open Work to see your roster. Start a shift when you begin and finish it when you leave. Your scheduled times stay separate.',
        ),
      if (widget.mode == ScheduleMode.schoolOnly ||
          widget.mode == ScheduleMode.workAndSchool)
        (
          Icons.school_outlined,
          'Study   /   Biology',
          'Add assignment',
          'Choose a due date for Biology.',
          'Keep up with classes',
          'Open Study to add classes, assignments and exams. Save your courses in Planner setup to reuse them.',
        ),
      (
        Icons.file_open_outlined,
        'More   /   Smart Import',
        'Review',
        'Check the date and time before saving.',
        'Review before saving',
        'In More, choose Smart Import and select your file. Check the dates and times, then save only the entries you want.',
      ),
      (
        Icons.widgets_outlined,
        'More',
        'Home-screen widgets',
        'Choose Next event or Today for your home screen.',
        'Make it yours',
        'Open More for Planner setup, widgets and Settings. Use Data & storage for backups. You can reopen this quick guide in More.',
      ),
    ];
    final (icon, section, action, result, title, body) = steps[_index];
    final last = _index == steps.length - 1;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: _index == 0 ? null : BackButton(onPressed: _back),
          title: Text('${_index + 1} of ${steps.length}'),
          actions: [
            if (!last)
              TextButton(onPressed: widget.onClose, child: const Text('Skip')),
          ],
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(24, 8, 24, 16),
          child: Align(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 472),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: last ? widget.onClose : () => _move(1),
                  child: Text(last ? 'Get started' : 'Next'),
                ),
              ),
            ),
          ),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: SingleChildScrollView(
                key: ValueKey(_index),

                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _index == 0
                          ? const StudyShiftBrandMark(size: 72)
                          : Icon(
                              icon,
                              size: 48,
                              color: theme.colorScheme.primary,
                            ),
                    ),
                    const SizedBox(height: 24),
                    Semantics(
                      header: true,
                      liveRegion: true,
                      child: Text(title, style: theme.textTheme.headlineMedium),
                    ),
                    const SizedBox(height: 12),

                    const SizedBox(height: 20),
                    Text('Practice only', style: theme.textTheme.labelLarge),
                    const SizedBox(height: 6),
                    Text(section, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    if (!_tried) ...[
                      Text(
                        'Tap the highlighted control.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const ValueKey('try-guide-action'),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: theme.colorScheme.primaryContainer,
                          foregroundColor: theme.colorScheme.onPrimaryContainer,
                          side: BorderSide(
                            color: theme.colorScheme.primary,
                            width: 2,
                          ),
                          minimumSize: const Size(48, 52),
                        ),
                        onPressed: () => setState(() => _tried = true),
                        icon: Icon(switch (icon) {
                          Icons.calendar_month_outlined ||
                          Icons.school_outlined => Icons.add,
                          Icons.work_outline => Icons.play_arrow_rounded,
                          _ => icon,
                        }),
                        label: Text(action),
                      ),
                    ] else
                      Semantics(
                        liveRegion: true,
                        child: Row(
                          children: [
                            Icon(
                              Icons.check_circle_outline,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                icon == Icons.work_outline
                                    ? switch (_shift) {
                                        _PracticeShift.working => result,
                                        _PracticeShift.paused => 'Paused',
                                        _PracticeShift.finished =>
                                          'Shift finished',
                                      }
                                    : result,
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (_tried && icon == Icons.work_outline)
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          if (_shift == _PracticeShift.finished)
                            TextButton(
                              onPressed: () => setState(() {
                                _tried = false;
                                _shift = _PracticeShift.working;
                              }),
                              child: const Text('Try again'),
                            )
                          else ...[
                            FilledButton.tonal(
                              onPressed: () => setState(() {
                                _shift = _shift == _PracticeShift.working
                                    ? _PracticeShift.paused
                                    : _PracticeShift.working;
                              }),
                              child: Text(
                                _shift == _PracticeShift.working
                                    ? 'Pause shift'
                                    : 'Resume shift',
                              ),
                            ),
                            TextButton(
                              onPressed: () => setState(
                                () => _shift = _PracticeShift.finished,
                              ),
                              child: const Text('Finish shift'),
                            ),
                          ],
                        ],
                      ),
                    const SizedBox(height: 16),
                    Text(body, style: theme.textTheme.bodyLarge),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
