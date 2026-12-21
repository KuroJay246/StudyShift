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

class _QuickGuideState extends State<QuickGuide> {
  int _index = 0;

  void _back() {
    if (_index == 0) {
      widget.onClose();
    } else {
      setState(() => _index--);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final steps = [
      (
        Icons.today_outlined,
        'Welcome to StudyShift',
        'Take a quick look around in under a minute. Today shows what comes next. You can turn on weather in Settings.',
      ),
      (
        Icons.calendar_month_outlined,
        'Plan a day',
        'Choose a date in Calendar and tap + to add an entry. Tap a saved entry to see its details.',
      ),
      if (widget.mode == ScheduleMode.workOnly ||
          widget.mode == ScheduleMode.workAndSchool)
        (
          Icons.work_outline,
          'Track your shifts',
          'Open Work to see your roster. Start a shift when you begin and finish it when you leave. Your scheduled times stay separate.',
        ),
      if (widget.mode == ScheduleMode.schoolOnly ||
          widget.mode == ScheduleMode.workAndSchool)
        (
          Icons.school_outlined,
          'Keep up with classes',
          'Open Study to add classes, assignments and exams. Save your courses in Planner setup to reuse them.',
        ),
      (
        Icons.file_open_outlined,
        'Review before saving',
        'In More, choose Smart Import and select your file. Check the dates and times, then save only the entries you want.',
      ),
      (
        Icons.widgets_outlined,
        'Make it yours',
        'Open More for Planner setup, widgets and Settings. Use Data & storage for backups. You can reopen this quick guide in More.',
      ),
    ];
    final (icon, title, body) = steps[_index];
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
                  onPressed: last
                      ? widget.onClose
                      : () => setState(() => _index++),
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
              child: ListView(
                key: ValueKey(_index),
                shrinkWrap: true,
                padding: const EdgeInsets.all(24),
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
                  Text(body, style: theme.textTheme.bodyLarge),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
