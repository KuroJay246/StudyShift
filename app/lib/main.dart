import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'application/dependencies.dart';
import 'application/usage_count.dart';
import 'platform/background_update.dart';
import 'platform/reminder_refill.dart';
import 'data/preferences_repository.dart';
import 'platform/startup_appearance_bridge.dart';
import 'platform/widget_launch_destination.dart';
import 'platform/secure_screen_bridge.dart';
import 'presentation/app.dart';

import 'presentation/app_theme.dart';
import 'presentation/app_update_launch_check.dart';
import 'presentation/startup_launch_gate.dart';

@pragma('vm:entry-point')
Future<void> refillStudyShiftReminders() => runReminderRefill();

@pragma('vm:entry-point')
Future<void> downloadStudyShiftUpdate(List<String> args) =>
    runUpdateWorker(args);

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(['Inter'], license);
  });
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    LicenseRegistry.addLicense(() async* {
      for (final name in const [
        'Tesseract4Android',
        'Tesseract',
        'tessdata_fast',
        'Leptonica',
        'libjpeg',
        'libpng',
      ]) {
        final text = await rootBundle.loadString('assets/ocr/$name.txt');
        yield LicenseEntryWithLineBreaks([name], text);
      }
    });
  }
  final startupAppearance = StartupAppearanceBridge.fromEntrypointArgs(args);
  final destination = WidgetLaunchDestinationBridge.fromEntrypointArgs(args);
  runApp(
    ProviderScope(
      overrides: [
        if (destination != null)
          widgetLaunchDestinationProvider.overrideWith(
            (ref) async => destination,
          ),
      ],
      child: MainApp(startupAppearance: startupAppearance),
    ),
  );
}

class MainApp extends ConsumerStatefulWidget {
  const MainApp({super.key, this.startupAppearance});

  final StartupAppearance? startupAppearance;

  @override
  ConsumerState<MainApp> createState() => _MainAppState();
}

class _MainAppState extends ConsumerState<MainApp> {
  ScheduleMode? _firstSetup;

  @override
  Widget build(BuildContext context) {
    final startupAppearance = widget.startupAppearance;
    ref.listen(appPreferencesProvider, (previous, next) {
      final transitioningMode = ref.read(scheduleModeTransitionProvider);
      if (transitioningMode != null &&
          next.value?.scheduleMode == transitioningMode) {
        ref
            .read(scheduleModeTransitionProvider.notifier)
            .finishIfMatches(transitioningMode);
      }
    });
    if (usageAvailable) {
      ref.watch(usageCounterProvider);
      ref.watch(installationCounterProvider);
    }
    ref.watch(widgetSnapshotSyncProvider);
    ref.watch(localReminderSyncProvider);
    final preferences = ref.watch(appPreferencesProvider);
    final transitioningMode = ref.watch(scheduleModeTransitionProvider);
    final scheduleItems = ref.watch(scheduleItemsProvider);
    final widgetLaunchDestination = ref.watch(widgetLaunchDestinationProvider);
    final startupError = preferences.hasError
        ? preferences.error
        : scheduleItems.hasError
        ? scheduleItems.error
        : null;
    final loadedPreferences = preferences.value;
    final scheduleMode = transitioningMode ?? loadedPreferences?.scheduleMode;
    if (loadedPreferences != null) {
      unawaited(StartupAppearanceBridge.sync(loadedPreferences));
      unawaited(
        SecureScreenBridge.sync(loadedPreferences.secureScreenEnabled ?? false),
      );
    }
    final accentTheme = loadedPreferences == null
        ? startupAppearance?.accentTheme ?? AccentTheme.studyShiftBlue
        : loadedPreferences.accentTheme ?? AccentTheme.studyShiftBlue;
    final themePreference = loadedPreferences == null
        ? startupAppearance?.theme
        : loadedPreferences.theme;
    final lightTheme = AppTheme.light(
      accentTheme: accentTheme,
      preferences: loadedPreferences,
    );
    final darkTheme = AppTheme.dark(
      accentTheme: accentTheme,
      preferences: loadedPreferences,
    );
    // Schedule pages render their own loading and retry states. Keep their
    // first frame responsive instead of making the splash wait for the entire
    // local schedule stream to emit.
    final ready =
        (loadedPreferences != null || transitioningMode != null) &&
        widgetLaunchDestination.hasValue;
    final destination = startupError != null
        ? StartupFailureScreen(
            onRetry: () {
              ref.invalidate(appPreferencesProvider);
              ref.invalidate(scheduleItemsProvider);
            },
          )
        : !ready
        ? const StartupLoadingScreen()
        : scheduleMode == null
        ? ModeSetupPage(
            onConfigured: (mode) => setState(() => _firstSetup = mode),
          )
        : ScheduleShell(
            mode: scheduleMode,
            onFirstGuideClosed: _firstSetup == null
                ? null
                : () => setState(() => _firstSetup = null),
            initialDestination: widgetLaunchDestination.value ?? 'today',
          );
    // Only the first successful setup opens the tour. Persisted modes
    // (including upgrades) go straight to the planner on later launches.
    final updateCheckedDestination =
        startupError == null && scheduleMode != null
        ? AppUpdateLaunchCheck(
            deferUntilGuideCloses: _firstSetup != null,
            child: destination,
          )
        : destination;
    return MaterialApp(
      title: 'StudyShift',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: switch (themePreference) {
        ThemePreference.light => ThemeMode.light,
        ThemePreference.dark => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      themeAnimationDuration: Duration.zero,
      builder: (context, child) {
        final brightness = switch (themePreference) {
          ThemePreference.light => Brightness.light,
          ThemePreference.dark => Brightness.dark,
          _ => MediaQuery.platformBrightnessOf(context),
        };
        final systemOverlayStyle =
            (brightness == Brightness.dark ? darkTheme : lightTheme)
                .appBarTheme
                .systemOverlayStyle!;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: systemOverlayStyle,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: StartupLaunchGate(
        ready: ready,
        finished: ready || startupError != null,
        accentTheme: accentTheme,
        child: updateCheckedDestination,
      ),
    );
  }
}
