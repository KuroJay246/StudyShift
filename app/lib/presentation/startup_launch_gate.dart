import 'dart:async';

import 'package:flutter/material.dart';

import '../data/preferences_repository.dart';
import 'startup_splash.dart';

class StartupLaunchGate extends StatefulWidget {
  const StartupLaunchGate({
    required this.ready,
    required this.finished,
    required this.child,
    this.accentTheme = AccentTheme.studyShiftBlue,
    super.key,
  });

  final bool ready;
  final bool finished;
  final Widget child;
  final AccentTheme accentTheme;
  @override
  State<StartupLaunchGate> createState() => _StartupLaunchGateState();
}

class _StartupLaunchGateState extends State<StartupLaunchGate> {
  Timer? _minimumTimer;
  bool _minimumElapsed = false;
  bool _enteredApp = false;
  bool _timersStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_timersStarted) return;
    _timersStarted = true;
    // Android keeps its native splash visible until Flutter draws the first
    // frame. Start our branded screen's minimum duration after that frame so
    // the OS splash cannot consume the whole animation while Flutter starts.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final reducedMotion = MediaQuery.disableAnimationsOf(context);
      _minimumTimer = Timer(
        Duration(milliseconds: reducedMotion ? 250 : 1200),
        _onMinimumElapsed,
      );
    });
  }

  @override
  void didUpdateWidget(covariant StartupLaunchGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    _enterWhenReady();
  }

  void _onMinimumElapsed() {
    if (!mounted) return;
    setState(() {
      _minimumElapsed = true;
      _enterWhenReady();
    });
  }

  void _enterWhenReady() {
    if (_minimumElapsed && widget.finished) _enteredApp = true;
  }

  @override
  void dispose() {
    _minimumTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _enterWhenReady();
    if (_enteredApp) {
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: KeyedSubtree(
          key: ValueKey(widget.child.runtimeType),
          child: widget.child,
        ),
      );
    }
    if (_minimumElapsed && !widget.finished) {
      return const StartupLoadingScreen();
    }
    return StudyShiftSplash(
      ready: widget.ready,
      accentTheme: widget.accentTheme,
    );
  }
}

class StartupLoadingScreen extends StatelessWidget {
  const StartupLoadingScreen({super.key});

  @override
  Widget build(BuildContext context) => _StartupStatus(
    children: [
      const ExcludeSemantics(child: CircularProgressIndicator()),
      const SizedBox(height: 20),
      Text(
        'Still loading your schedule…',
        style: Theme.of(context).textTheme.bodyLarge,
        textAlign: TextAlign.center,
      ),
    ],
  );
}

class StartupFailureScreen extends StatelessWidget {
  const StartupFailureScreen({required this.onRetry, super.key});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = MediaQuery.sizeOf(context).height < 340;
    return _StartupStatus(
      children: [
        if (!compact) ...[
          Icon(
            Icons.event_busy_rounded,
            size: 44,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(height: 16),
        ],
        Semantics(
          header: true,
          child: Text(
            compact
                ? 'Schedule unavailable'
                : 'Your schedule could not be opened',
            style: theme.textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'If this happens again, reopen StudyShift.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
        SizedBox(height: compact ? 12 : 20),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: const Text('Try again'),
        ),
      ],
    );
  }
}

class _StartupStatus extends StatelessWidget {
  const _StartupStatus({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: 24,
              vertical: MediaQuery.sizeOf(context).height < 340 ? 12 : 24,
            ),
            child: Semantics(
              liveRegion: true,
              child: Column(mainAxisSize: MainAxisSize.min, children: children),
            ),
          ),
        ),
      ),
    ),
  );
}
