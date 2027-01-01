import 'package:flutter/material.dart';

import 'widgets/guide_highlight.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/dependencies.dart';
import '../data/preferences_repository.dart';
import '../domain/schedule.dart';
import '../platform/local_reminders.dart';
import '../platform/widget_launch_destination.dart';
import 'motion.dart';
import 'screens/schedule_pages.dart';
import 'screens/settings_page.dart';
import 'screens/quick_guide.dart';
import 'screens/event_editor_page.dart';
import 'widgets/schedule_details_sheet.dart';
import 'widgets/navigation_page_track.dart';
import 'widgets/study_shift_navigation_bar.dart';
import 'widgets/shift_icon.dart';
import 'widgets/shift_brand_mark.dart';

enum _StudyAddSelection { classSession, assignment, examination }

enum _ScheduleAddSelection {
  work,
  classSession,
  assignment,
  examination,
  personal,
}

class ModeSetupPage extends ConsumerStatefulWidget {
  const ModeSetupPage({super.key, this.onConfigured});

  final ValueChanged<ScheduleMode>? onConfigured;

  @override
  ConsumerState<ModeSetupPage> createState() => _ModeSetupPageState();
}

class _ModeSetupPageState extends ConsumerState<ModeSetupPage> {
  ScheduleMode? _savingMode;

  Future<void> _saveMode(ScheduleMode mode) async {
    if (_savingMode != null) return;
    setState(() => _savingMode = mode);
    try {
      await ref.read(preferencesRepositoryProvider).setScheduleMode(mode);
      if (!mounted) return;
      widget.onConfigured?.call(mode);
      ref.read(scheduleModeTransitionProvider.notifier).begin(mode);
      ref.invalidate(appPreferencesProvider);
      if (mounted) setState(() => _savingMode = null);
    } catch (_) {
      if (!mounted) return;
      setState(() => _savingMode = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your choice could not be saved. Try again.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final modes = [
      (
        ScheduleMode.workOnly,
        'Work',
        'Keep shifts, training, leave and days off together.',
        Icons.work_outline_rounded,
      ),
      (
        ScheduleMode.schoolOnly,
        'School',
        'See classes and the week ahead in one place.',
        Icons.school_outlined,
      ),
      (
        ScheduleMode.workAndSchool,
        'Work + School',
        'Bring both schedules together and spot clashes.',
        Icons.calendar_month_rounded,
      ),
      (
        ScheduleMode.personalPlanner,
        'Personal planner',
        'Plan appointments and everyday commitments.',
        Icons.event_note_rounded,
      ),
    ];
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 48, 24, 32),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0B1F5B),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(5),
                    child: const StudyShiftBrandMark(size: 54),
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  'A schedule that fits your life',
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                Text(
                  'Your plans stay on this device. Choose what you want to organize; you can change this later without deleting events.',
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: 28),
                for (final (mode, title, detail, icon) in modes) ...[
                  _ModeChoice(
                    title: title,
                    detail: detail,
                    icon: icon,
                    isSaving: _savingMode == mode,
                    onTap: _savingMode == null ? () => _saveMode(mode) : null,
                  ),
                  const SizedBox(height: 12),
                ],
                if (_savingMode != null) ...[
                  const SizedBox(height: 4),
                  const Center(child: Text('Saving your choice…')),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 18,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'No account needed. Your schedule is stored locally.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeChoice extends StatelessWidget {
  const _ModeChoice({
    required this.title,
    required this.detail,
    required this.icon,
    required this.isSaving,
    required this.onTap,
  });
  final String title;
  final String detail;
  final IconData icon;
  final bool isSaving;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary, size: 26),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(detail, style: Theme.of(context).textTheme.bodyMedium),
                ],
              ),
            ),
            const SizedBox(width: 8),
            isSaving
                ? const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.arrow_forward_rounded),
          ],
        ),
      ),
    ),
  );
}

enum _Destination { today, week, work, school, plans, more }

class _NavItem {
  const _NavItem(this.destination, this.label, this.icon, this.selectedIcon);
  final _Destination destination;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class ScheduleShell extends ConsumerStatefulWidget {
  const ScheduleShell({
    super.key,
    required this.mode,
    this.clock,
    this.initialDestination = 'today',
    this.onFirstGuideClosed,
  });
  final ScheduleMode mode;
  final DateTime Function()? clock;
  final String initialDestination;
  final VoidCallback? onFirstGuideClosed;

  @override
  ConsumerState<ScheduleShell> createState() => _ScheduleShellState();
}

class _ScheduleShellState extends ConsumerState<ScheduleShell>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late _Destination _selected;
  late int? _guideStep = widget.onFirstGuideClosed == null ? null : 0;
  bool _exploring = false;

  void _explore(GuideTarget target, int step) {
    final destination = switch (target) {
      GuideTarget.today => _Destination.today,
      GuideTarget.calendar => _Destination.week,
      GuideTarget.work => _Destination.work,
      GuideTarget.study => _Destination.school,
      _ => throw ArgumentError.value(target),
    };
    setState(() {
      _guideStep = step;
      _exploring = true;
    });
    final items = _items;
    _navigateToIndex(
      items.indexWhere((item) => item.destination == destination),
      items,
    );
  }

  void _returnToGuide() => setState(() => _exploring = false);

  void _closeGuide() {
    setState(() => _guideStep = null);
    if (widget.onFirstGuideClosed != null) {
      widget.onFirstGuideClosed!();
    } else {
      final items = _items;
      _navigateToIndex(items.length - 1, items);
    }
  }

  late final AnimationController _pageSettleController;
  late CivilDate _selectedDay;
  bool _followingToday = true;
  ReminderDestination? _pendingReminderDestination;
  WidgetDestinationTap? _pendingWidgetDestination;
  String? _lastOpenedReminder;
  double _destinationSwipeDistance = 0;
  late final ValueNotifier<double> _pagePosition;
  double _settleStart = 0;
  double _settleEnd = 0;
  int _gestureStartIndex = 0;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  static _Destination _destinationFor(String value) => switch (value) {
    'week' => _Destination.week,
    'work' => _Destination.work,
    'study' => _Destination.school,
    'plans' => _Destination.plans,
    'more' => _Destination.more,
    _ => _Destination.today,
  };

  @override
  void initState() {
    super.initState();
    final tap = WidgetDestinationTap.parse(widget.initialDestination);
    _selected = _destinationFor(tap?.destination ?? widget.initialDestination);
    _pendingReminderDestination = tap?.occurrence;
    final initialIndex = _items.indexWhere(
      (item) => item.destination == _selected,
    );
    // Launcher widgets can outlive a change of planner mode.
    if (initialIndex < 0) {
      _selected = _Destination.today;
      _pendingReminderDestination = null;
    }
    _pagePosition = ValueNotifier<double>(
      (initialIndex < 0 ? 0 : initialIndex).toDouble(),
    );
    _gestureStartIndex = _pagePosition.value.round();
    _pageSettleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    )..addListener(_handlePageSettleTick);
    final now = _now();
    _selectedDay = CivilDate.fromDateTime(now);
    _foregroundMinute = now.millisecondsSinceEpoch ~/ 60000;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pageSettleController.dispose();
    _pagePosition.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ScheduleShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode == widget.mode) return;

    final items = _items;
    if (!items.any((item) => item.destination == _selected)) {
      _selected = _Destination.today;
    }
    final index = items.indexWhere((item) => item.destination == _selected);
    _pageSettleController
      ..stop()
      ..value = 1;
    _destinationSwipeDistance = 0;
    _settleStart = index.toDouble();
    _settleEnd = index.toDouble();
    _gestureStartIndex = index;
    _pagePosition.value = index.toDouble();
  }

  int? _foregroundMinute;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      final started = _foregroundMinute;
      _foregroundMinute = null;
      if (started != null &&
          started != _now().millisecondsSinceEpoch ~/ 60000) {
        // Returning Home can stop frames before a lazy invalidation rebuilds.
        ref.invalidate(widgetSnapshotSyncProvider);
        ref.read(widgetSnapshotSyncProvider);
      }
    }
    if (state == AppLifecycleState.resumed) {
      _foregroundMinute = _now().millisecondsSinceEpoch ~/ 60000;
      ref.invalidate(deviceTimeZoneIdProvider);
      // Time can advance without any database stream emitting a change.
      ref.invalidate(widgetSnapshotSyncProvider);
    }
    _followLocalDate();
  }

  void _followLocalDate() {
    if (!_followingToday) return;
    final today = CivilDate.fromDateTime(_now());
    if (_selectedDay != today) setState(() => _selectedDay = today);
  }

  void _focusDay(CivilDate date) {
    setState(() {
      // A browsed date stays pinned even if the clock later catches up.
      _followingToday = date == CivilDate.fromDateTime(_now());
      _selectedDay = date;
    });
  }

  List<_NavItem> get _items {
    final items = <_NavItem>[
      const _NavItem(
        _Destination.today,
        'Today',
        Icons.home_outlined,
        Icons.home_rounded,
      ),
      const _NavItem(
        _Destination.week,
        'Calendar',
        Icons.calendar_month_outlined,
        Icons.calendar_month_rounded,
      ),
    ];
    if (widget.mode == ScheduleMode.workOnly ||
        widget.mode == ScheduleMode.workAndSchool) {
      items.add(
        const _NavItem(
          _Destination.work,
          'Work',
          Icons.work_outline_rounded,
          Icons.work_rounded,
        ),
      );
    }
    if (widget.mode == ScheduleMode.schoolOnly ||
        widget.mode == ScheduleMode.workAndSchool) {
      items.add(
        const _NavItem(
          _Destination.school,
          'Study',
          Icons.school_outlined,
          Icons.school_rounded,
        ),
      );
    }
    if (widget.mode == ScheduleMode.personalPlanner) {
      items.add(
        const _NavItem(
          _Destination.plans,
          'Plans',
          Icons.event_note_outlined,
          Icons.event_note_rounded,
        ),
      );
    }
    items.add(
      const _NavItem(
        _Destination.more,
        'More',
        Icons.grid_view_outlined,
        Icons.grid_view_rounded,
      ),
    );
    return items;
  }

  String get _title =>
      _items.firstWhere((item) => item.destination == _selected).label;

  Widget _page(_Destination destination) => switch (destination) {
    _Destination.today => TodayPage(
      selectedDay: _selectedDay,
      mode: widget.mode,
      onAdd: _canAdd ? () => _add(initialDate: _selectedDay) : null,
      clock: _now,
      onSelectedDateChanged: _focusDay,
      onClockTick: _followLocalDate,
    ),
    _Destination.week => WeekPage(
      focusDate: _selectedDay,
      onFocusDateChanged: _focusDay,
    ),
    _Destination.work => WorkPage(clock: widget.clock),
    _Destination.school => const StudyPage(),
    _Destination.plans => const PlansPage(),
    _Destination.more => SettingsPage(
      mode: widget.mode,
      onGuide: () => setState(() {
        _guideStep = 0;
        _exploring = false;
      }),
    ),
  };

  bool _hasVisibleScheduleEntries(List<ScheduleItem> items) {
    final queries = ref.read(scheduleQueriesProvider);
    if (_selected == _Destination.today) {
      return queries.forDay(items, _selectedDay).isNotEmpty;
    }
    final kinds = switch (_selected) {
      _Destination.work => const {ScheduleKind.work},
      _Destination.school => const {
        ScheduleKind.classSession,
        ScheduleKind.deadline,
      },
      _Destination.plans => const {ScheduleKind.personal},
      _ => const <ScheduleKind>{},
    };
    if (kinds.isEmpty) return false;
    final today = CivilDate.fromDateTime(_now());
    return queries
        .forRange(items, today, today.addDays(90))
        .any((event) => kinds.contains(event.item.kind));
  }

  void _navigateToIndex(int index, List<_NavItem> items) {
    if (index < 0 || index >= items.length) return;
    _settleToIndex(index, items);
  }

  void _settleToIndex(
    int index,
    List<_NavItem> items, {
    double? visualTargetIndex,
  }) {
    if (index < 0 || index >= items.length) return;
    final destination = items[index].destination;
    if (_selected == destination &&
        (_pagePosition.value - index).abs() < 0.001) {
      return;
    }
    final duration = AppMotion.duration(context, AppMotion.change);
    _pageSettleController.stop();
    _settleStart = _pagePosition.value;
    _settleEnd = visualTargetIndex ?? index.toDouble();
    setState(() => _selected = destination);
    if (duration <= Duration.zero) {
      _pagePosition.value = _settleEnd;
    } else {
      _pageSettleController.duration = duration;
      _pageSettleController
        ..reset()
        ..forward();
    }
  }

  void _handlePageSettleTick() {
    final progress = Curves.easeOutCubic.transform(_pageSettleController.value);
    _pagePosition.value = _settleStart + (_settleEnd - _settleStart) * progress;
    if (_pageSettleController.value >= 1) {
      final index = _items.indexWhere((item) => item.destination == _selected);
      if (index >= 0) _pagePosition.value = index.toDouble();
    }
  }

  void _startDestinationDrag() {
    _pageSettleController.stop();
    _destinationSwipeDistance = 0;
    _gestureStartIndex = _pagePosition.value.round();
  }

  void _updateDestinationDrag(DragUpdateDetails details, double width) {
    _updateDestinationDragBy(details.primaryDelta ?? 0, width);
  }

  void _updateDestinationDragBy(double primaryDelta, double width) {
    if (width <= 0) return;
    _destinationSwipeDistance += primaryDelta;
    _updateDestinationDragTo(_destinationSwipeDistance, width);
  }

  void _updateDestinationDragTo(double distance, double width) {
    if (width <= 0) return;
    _destinationSwipeDistance = distance;
    final items = _items;
    _pagePosition.value = (_gestureStartIndex - distance / width)
        .clamp(-1, items.length)
        .toDouble();
  }

  void _finishDestinationDrag(DragEndDetails details, List<_NavItem> items) {
    final velocity = details.primaryVelocity ?? 0;
    var targetIndex = _gestureStartIndex;
    var visualTargetIndex = _gestureStartIndex.toDouble();
    if (_destinationSwipeDistance.abs() >= 80 || velocity.abs() >= 120) {
      final directionSource = _destinationSwipeDistance.abs() >= 80
          ? _destinationSwipeDistance
          : velocity;
      visualTargetIndex = (_gestureStartIndex + (directionSource < 0 ? 1 : -1))
          .clamp(-1, items.length)
          .toDouble();
      targetIndex =
          ((visualTargetIndex.round() % items.length) + items.length) %
          items.length;
    }
    _settleToIndex(targetIndex, items, visualTargetIndex: visualTargetIndex);
  }

  // Keep only the latest external request. Never dismiss an editor or open a
  // second route over a dialog. ModalRoute rebuilds us on return to the shell.
  void _schedulePendingNavigation() {
    if (_pendingReminderDestination == null &&
        _pendingWidgetDestination == null) {
      return;
    }
    final route = ModalRoute.of(context);
    if (_guideStep != null || route?.isCurrent == false) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _guideStep != null || route?.isCurrent == false) return;
      final tap = _pendingWidgetDestination;
      if (tap != null) {
        _pendingWidgetDestination = null;
        if (tap.isCancelled) return;
        final tab = _destinationFor(tap.destination);
        final items = _items;
        final index = items.indexWhere((item) => item.destination == tab);
        _navigateToIndex(index < 0 ? 0 : index, items);
        if (index < 0) {
          _pendingReminderDestination = null;
          return;
        }
        _pendingReminderDestination = tap.occurrence;
      }
      final destination = _pendingReminderDestination;
      if (destination == null) return;
      final items = ref.read(scheduleItemsProvider).asData?.value;
      if (items == null) return;
      _pendingReminderDestination = null;
      final occurrence = destination.resolve(items);
      if (occurrence == null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('This event is no longer available.')),
        );
        return;
      }
      final identity = '${occurrence.item.id}|${occurrence.date}';
      if (_lastOpenedReminder == identity) return;
      _lastOpenedReminder = identity;
      try {
        await showScheduleDetails(
          context,
          ref,
          occurrence.item,
          occurrenceDate: occurrence.date,
        );
      } finally {
        // Suppress duplicate taps while this detail page is open, but let a
        // later tap reopen it after the user closes the page.
        if (_lastOpenedReminder == identity) _lastOpenedReminder = null;
      }
    });
  }

  bool get _canAdd => _selected != _Destination.more;

  Future<void> _add({CivilDate? initialDate}) async {
    if (_selected == _Destination.school) {
      await _addFromSchool(initialDate);
      return;
    }
    if (_selected == _Destination.work ||
        (_selected == _Destination.today &&
            widget.mode == ScheduleMode.workOnly)) {
      await _addFromWork(initialDate);
      return;
    }
    final directKind = switch (_selected) {
      _Destination.work => ScheduleKind.work,
      _Destination.school => null,
      _Destination.plans => ScheduleKind.personal,
      _ when widget.mode == ScheduleMode.workOnly => ScheduleKind.work,
      _ when widget.mode == ScheduleMode.schoolOnly =>
        ScheduleKind.classSession,
      _ when widget.mode == ScheduleMode.personalPlanner =>
        ScheduleKind.personal,
      _ => null,
    };
    if (directKind != null) {
      await _openEventEditor(directKind, initialDate: initialDate);
      return;
    }

    final selection = await _chooseKind();
    if (selection == null || !mounted) return;
    final kind = switch (selection) {
      _ScheduleAddSelection.work => ScheduleKind.work,
      _ScheduleAddSelection.classSession => ScheduleKind.classSession,
      _ScheduleAddSelection.personal => ScheduleKind.personal,
      _ScheduleAddSelection.assignment ||
      _ScheduleAddSelection.examination => ScheduleKind.deadline,
    };
    final deadlineType = switch (selection) {
      _ScheduleAddSelection.assignment => DeadlineType.assignment,
      _ScheduleAddSelection.examination => DeadlineType.examination,
      _ => null,
    };
    await _openEventEditor(
      kind,
      initialDate: initialDate,
      deadlineType: deadlineType,
    );
  }

  Future<void> _openEventEditor(
    ScheduleKind kind, {
    CivilDate? initialDate,
    DeadlineType? deadlineType,
    WorkCategory? initialWorkCategory,
  }) async {
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => EventEditorPage(
          kind: kind,
          initialDate: initialDate,
          initialDeadlineType: deadlineType,
          initialWorkCategory: initialWorkCategory,
        ),
      ),
    );
  }

  Future<void> _addFromWork(CivilDate? initialDate) async {
    const options = <({WorkCategory category, String label, IconData icon})>[
      (
        category: WorkCategory.shift,
        label: 'Shift',
        icon: Icons.work_outline_rounded,
      ),
      (
        category: WorkCategory.callOut,
        label: 'Call-out',
        icon: Icons.event_available_outlined,
      ),
      (
        category: WorkCategory.overtime,
        label: 'Overtime',
        icon: Icons.more_time_rounded,
      ),
      (
        category: WorkCategory.training,
        label: 'Training',
        icon: Icons.school_outlined,
      ),
      (
        category: WorkCategory.dayOff,
        label: 'Day off',
        icon: Icons.event_busy_rounded,
      ),
      (
        category: WorkCategory.restDay,
        label: 'Rest day',
        icon: Icons.bedtime_outlined,
      ),
      (
        category: WorkCategory.leave,
        label: 'Leave',
        icon: Icons.beach_access_outlined,
      ),
    ];
    final category = await showModalBottomSheet<WorkCategory>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Add work entry',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                const SizedBox(height: 12),
                for (final option in options)
                  ListTile(
                    leading: Icon(option.icon),
                    title: Text(option.label),
                    onTap: () => Navigator.pop(context, option.category),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (category == null || !mounted) return;
    await _openEventEditor(
      ScheduleKind.work,
      initialDate: initialDate,
      initialWorkCategory: category,
    );
  }

  Future<void> _addFromSchool(CivilDate? initialDate) async {
    final selection = await showModalBottomSheet<_StudyAddSelection>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Add to school',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  leading: const ShiftIcon('graduation-cap'),
                  title: const Text('Class'),
                  onTap: () =>
                      Navigator.pop(context, _StudyAddSelection.classSession),
                ),
                ListTile(
                  leading: const ShiftIcon('clipboard-check'),
                  title: const Text('Assignment'),
                  onTap: () =>
                      Navigator.pop(context, _StudyAddSelection.assignment),
                ),
                ListTile(
                  leading: const ShiftIcon('calendar-check'),
                  title: const Text('Examination'),
                  onTap: () =>
                      Navigator.pop(context, _StudyAddSelection.examination),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selection == null || !mounted) return;
    final kind = selection == _StudyAddSelection.classSession
        ? ScheduleKind.classSession
        : ScheduleKind.deadline;
    final deadlineType = switch (selection) {
      _StudyAddSelection.classSession => null,
      _StudyAddSelection.assignment => DeadlineType.assignment,
      _StudyAddSelection.examination => DeadlineType.examination,
    };
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => EventEditorPage(
          kind: kind,
          initialDate: initialDate,
          initialDeadlineType: deadlineType,
        ),
      ),
    );
  }

  Future<_ScheduleAddSelection?>
  _chooseKind() => showModalBottomSheet<_ScheduleAddSelection>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Add to your schedule',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 12),
              if (widget.mode == ScheduleMode.workAndSchool) ...[
                ListTile(
                  leading: const ShiftIcon('briefcase-business'),
                  title: const Text('Work shift'),
                  onTap: () =>
                      Navigator.pop(context, _ScheduleAddSelection.work),
                ),
                ListTile(
                  leading: const ShiftIcon('graduation-cap'),
                  title: const Text('Class'),
                  onTap: () => Navigator.pop(
                    context,
                    _ScheduleAddSelection.classSession,
                  ),
                ),
                ListTile(
                  leading: const ShiftIcon('clipboard-check'),
                  title: const Text('Assignment'),
                  onTap: () =>
                      Navigator.pop(context, _ScheduleAddSelection.assignment),
                ),
                ListTile(
                  leading: const ShiftIcon('calendar-check'),
                  title: const Text('Examination'),
                  onTap: () =>
                      Navigator.pop(context, _ScheduleAddSelection.examination),
                ),
              ] else ...[
                ListTile(
                  leading: const ShiftIcon('calendar-plus-2'),
                  title: const Text('Personal event'),
                  onTap: () =>
                      Navigator.pop(context, _ScheduleAddSelection.personal),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    ref.listen(warmWidgetDestinationsProvider, (previous, next) {
      next.whenData((tap) {
        final target = tap.occurrence;
        if (target != null &&
            _lastOpenedReminder ==
                '${target.itemId}|${target.occurrenceDate}') {
          return;
        }
        setState(() {
          _pendingReminderDestination = null;
          _pendingWidgetDestination = tap;
        });
      });
    });
    ref.listen(reminderDestinationsProvider, (previous, next) {
      next.whenData((destination) {
        if (_lastOpenedReminder ==
            '${destination.itemId}|${destination.occurrenceDate}') {
          return;
        }
        setState(() {
          _pendingReminderDestination = destination;
          _pendingWidgetDestination = null;
        });
      });
    });
    _schedulePendingNavigation();
    final items = _items;
    final selectedIndex = items.indexWhere(
      (item) => item.destination == _selected,
    );
    final size = MediaQuery.sizeOf(context);
    final useNavigationRail =
        size.width >= 600 && (size.height >= 480 || size.width > size.height);
    final compactHeight = size.height < 480;
    final hasVisibleEntries = ref
        .watch(scheduleItemsProvider)
        .maybeWhen(data: _hasVisibleScheduleEntries, orElse: () => false);
    final addTooltip = switch (_selected) {
      _Destination.work => 'Add work entry',
      _Destination.school => 'Add a class, assignment, or exam',
      _Destination.plans => 'Add plan',
      _Destination.week => 'Add event',
      _Destination.today => 'Add event',
      _Destination.more => 'Add event',
    };
    final planner = Scaffold(
      appBar: AppBar(
        leading: _exploring ? BackButton(onPressed: _returnToGuide) : null,
        title: GestureDetector(
          key: const Key('schedule-primary-swipe-handle'),
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => _startDestinationDrag(),
          onHorizontalDragUpdate: (details) =>
              _updateDestinationDrag(details, MediaQuery.sizeOf(context).width),
          onHorizontalDragEnd: (details) =>
              _finishDestinationDrag(details, items),
          child: SizedBox(
            width: double.infinity,
            child: AnimatedSwitcher(
              duration: AppMotion.duration(context, AppMotion.change),
              reverseDuration: AppMotion.duration(context, AppMotion.exit),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInOutCubic,
              transitionBuilder: AppMotion.sharedFadeSlide,
              layoutBuilder: (currentChild, previousChildren) => Stack(
                alignment: Alignment.centerLeft,
                clipBehavior: Clip.none,
                children: [...previousChildren, ?currentChild],
              ),
              child: _selected == _Destination.today
                  ? const StudyShiftWordmark(key: ValueKey(_Destination.today))
                  : Text(_title, key: ValueKey(_selected)),
            ),
          ),
        ),
        actions: [
          if (_canAdd &&
              _selected != _Destination.today &&
              (_selected == _Destination.week ||
                  _selected == _Destination.work ||
                  _selected == _Destination.school ||
                  compactHeight ||
                  hasVisibleEntries))
            GuideHighlight(
              hint: 'Open the entry form',
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 12),
                child: IconButton.filledTonal(
                  style: IconButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    minimumSize: const Size.square(40),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  tooltip: addTooltip,
                  onPressed: () => _add(
                    initialDate: _selected == _Destination.week
                        ? _selectedDay
                        : null,
                  ),
                  icon: const ShiftIcon('plus'),
                ),
              ),
            ),
        ],
      ),
      body: Row(
        children: [
          if (useNavigationRail)
            NavigationRail(
              selectedIndex: selectedIndex,
              labelType: compactHeight
                  ? NavigationRailLabelType.none
                  : NavigationRailLabelType.all,
              scrollable: true,
              onDestinationSelected: (index) => _navigateToIndex(index, items),
              destinations: [
                for (final item in items)
                  NavigationRailDestination(
                    icon: Icon(item.icon),
                    selectedIcon: Icon(item.selectedIcon),
                    label: Text(item.label),
                  ),
              ],
            ),
          Expanded(
            child: ClipRect(
              key: const Key('schedule-page-viewport'),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final pageTrack = NavigationPageTrack(
                    pagePosition: _pagePosition,
                    pageWidth: constraints.maxWidth,
                    selectedIndex: selectedIndex,
                    pages: [
                      for (final item in items)
                        _RetainedDestinationPage(
                          key: ValueKey(item.destination),
                          child: _page(item.destination),
                        ),
                    ],
                  );
                  // The week calendar has its own horizontal range/day
                  // gestures. Keep its body gestures local; its app-bar title
                  // remains the unambiguous route-swipe handle. Work and the
                  // other destinations support swiping through the main tabs.
                  if (_selected == _Destination.week) {
                    return KeyedSubtree(
                      key: const Key('schedule-main-pages'),
                      child: pageTrack,
                    );
                  }
                  return GestureDetector(
                    key: const Key('schedule-main-pages'),
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (_) => _startDestinationDrag(),
                    onHorizontalDragUpdate: (details) =>
                        _updateDestinationDrag(details, constraints.maxWidth),
                    onHorizontalDragEnd: (details) =>
                        _finishDestinationDrag(details, items),
                    child: pageTrack,
                  );
                },
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: useNavigationRail
          ? null
          : StudyShiftNavigationBar(
              selectedIndex: selectedIndex,
              onDestinationSelected: (index) => _navigateToIndex(index, items),
              destinations: [
                for (final item in items)
                  NavigationDestination(
                    icon: Icon(item.icon),
                    selectedIcon: Icon(item.selectedIcon),
                    label: item.label,
                  ),
              ],
            ),
      floatingActionButton:
          _canAdd &&
              _selected != _Destination.today &&
              _selected != _Destination.work &&
              _selected != _Destination.school &&
              _selected != _Destination.week &&
              !compactHeight &&
              !hasVisibleEntries
          ? GuideHighlight(
              hint: 'Open the entry form',
              child: FloatingActionButton(
                tooltip: addTooltip,
                onPressed: () => _add(
                  initialDate:
                      _selected == _Destination.today ||
                          _selected == _Destination.week
                      ? _selectedDay
                      : null,
                ),
                child: const Icon(Icons.add_rounded),
              ),
            )
          : null,
    );
    final step = _guideStep;
    final showingGuide = step != null && !_exploring;
    return PopScope(
      canPop: !_exploring,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _exploring) _returnToGuide();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: showingGuide,
            child: GuideScope(
              active: _exploring,
              child: TickerMode(enabled: !showingGuide, child: planner),
            ),
          ),
          if (showingGuide)
            QuickGuide(
              mode: widget.mode,
              initialStep: step,
              onExplore: _explore,
              onClose: _closeGuide,
            ),
        ],
      ),
    );
  }
}

class _RetainedDestinationPage extends StatefulWidget {
  const _RetainedDestinationPage({super.key, required this.child});

  final Widget child;

  @override
  State<_RetainedDestinationPage> createState() =>
      _RetainedDestinationPageState();
}

class _RetainedDestinationPageState extends State<_RetainedDestinationPage>
    with AutomaticKeepAliveClientMixin<_RetainedDestinationPage> {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
