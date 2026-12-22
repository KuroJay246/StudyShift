import 'package:flutter/material.dart';

import '../widgets/guide_highlight.dart';

import '../../data/preferences_repository.dart';
import '../widgets/shift_brand_mark.dart';
import 'schedule_import_page.dart';
import 'widget_appearance_page.dart';

enum GuideTarget { today, calendar, work, study, smartImport, widgets }

class QuickGuide extends StatefulWidget {
  const QuickGuide({
    super.key,
    required this.mode,
    required this.onClose,
    required this.onExplore,
    this.initialStep = 0,
  });
  final int initialStep;
  final void Function(GuideTarget, int) onExplore;

  final ScheduleMode mode;
  final VoidCallback onClose;

  @override
  State<QuickGuide> createState() => _QuickGuideState();
}

class _QuickGuideState extends State<QuickGuide> {
  late int _index = widget.initialStep;

  void _move(int delta) => setState(() => _index += delta);

  void _open(GuideTarget target) {
    final page = switch (target) {
      GuideTarget.smartImport => const ScheduleImportPage(),
      GuideTarget.widgets => const WidgetAppearancePage(),
      _ => null,
    };
    if (page == null) {
      widget.onExplore(target, _index);
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => GuideScope(active: true, child: page),
        ),
      );
    }
  }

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
        GuideTarget.today,
        'Open Today',
        'Welcome to StudyShift',
        'Take a quick look around in under a minute. Today shows what comes next. You can turn on weather in Settings.',
      ),
      (
        Icons.calendar_month_outlined,
        GuideTarget.calendar,
        'Open Calendar',
        'Plan a day',
        'Choose a date in Calendar and tap + to add an entry. Tap a saved entry to see its details.',
      ),
      if (widget.mode == ScheduleMode.workOnly ||
          widget.mode == ScheduleMode.workAndSchool)
        (
          Icons.work_outline,
          GuideTarget.work,
          'Open Work',
          'Track your shifts',
          'Use + to add a shift. Open a saved shift to start or finish it. Your rostered times stay separate.',
        ),
      if (widget.mode == ScheduleMode.schoolOnly ||
          widget.mode == ScheduleMode.workAndSchool)
        (
          Icons.school_outlined,
          GuideTarget.study,
          'Open Study',
          'Keep up with classes',
          'Open Study to add classes, assignments and exams. Save your courses in Planner setup to reuse them.',
        ),
      (
        Icons.file_open_outlined,
        GuideTarget.smartImport,
        'Open Smart Import',
        'Review before saving',
        'In More, choose Smart Import and select your file. Check the dates and times, then save only the entries you want.',
      ),
      (
        Icons.widgets_outlined,
        GuideTarget.widgets,
        'Open Home-screen widgets',
        'Make it yours',
        'Open More for Planner setup, widgets and Settings. Use Data & storage for backups. You can reopen this quick guide in More.',
      ),
    ];
    final (icon, target, action, title, body) = steps[_index];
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
                    const SizedBox(height: 20),
                    Text(body, style: theme.textTheme.bodyLarge),
                    const SizedBox(height: 20),
                    FilledButton.tonalIcon(
                      key: const ValueKey('guide-open'),
                      onPressed: () => _open(target),
                      icon: Icon(icon),
                      label: Text(action),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Look for the outlined area. Use Back to return here.',
                      style: theme.textTheme.bodyMedium,
                    ),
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
