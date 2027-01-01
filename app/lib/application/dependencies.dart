import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';

import '../data/preferences_repository.dart';
import '../data/academic_term_repository.dart';
import '../data/schedule_database.dart';
import '../data/schedule_repository.dart';
import '../data/schedule_import_history_repository.dart';
import '../data/supervisor_repository.dart';
import '../data/work_code_legend_repository.dart';
import '../data/work_overtime_repository.dart';
import '../data/work_occurrence_coworker_repository.dart';
import '../data/work_session_repository.dart';
import '../data/weather_repository.dart';
import '../data/open_meteo_weather_service.dart';
import '../domain/schedule.dart';
import '../domain/work_overtime.dart';
import '../domain/work_occurrence_coworkers.dart';
import '../domain/work_session.dart';
import '../domain/supervisor_profile.dart';
import '../domain/academic_term.dart';
import '../domain/schedule_engine.dart';
import '../platform/widget_snapshot_publisher.dart';
import '../platform/widget_snapshot_store.dart';
import '../platform/secure_screen_bridge.dart';
import '../platform/widget_launch_destination.dart';
import '../platform/device_time_zone.dart';
import '../platform/approximate_location_bridge.dart';
import '../platform/local_reminders.dart';
import '../platform/reminder_refill.dart';
import 'schedule_queries.dart';
import 'day_availability.dart';

final scheduleDatabaseProvider = Provider<ScheduleDatabase>((ref) {
  final database = ScheduleDatabase();
  ref.onDispose(database.close);
  return database;
});

final scheduleRepositoryProvider = Provider<ScheduleRepository>(
  (ref) => ScheduleRepository(ref.watch(scheduleDatabaseProvider)),
);

final workOvertimeRepositoryProvider = Provider<WorkOvertimeRepository>(
  (ref) => WorkOvertimeRepository(ref.watch(scheduleDatabaseProvider)),
);

final workOvertimeAdjustmentsProvider =
    StreamProvider<List<WorkOvertimeAdjustment>>(
      (ref) => ref.watch(workOvertimeRepositoryProvider).watchAll(),
    );

final workSessionRepositoryProvider = Provider<WorkSessionRepository>(
  (ref) => WorkSessionRepository(ref.watch(scheduleDatabaseProvider)),
);

final workSessionsProvider = StreamProvider<List<WorkSession>>(
  (ref) => ref.watch(workSessionRepositoryProvider).watchAll(),
);

final workOccurrenceCoworkerRepositoryProvider =
    Provider<WorkOccurrenceCoworkerRepository>(
      (ref) =>
          WorkOccurrenceCoworkerRepository(ref.watch(scheduleDatabaseProvider)),
    );

final workOccurrenceCoworkersProvider =
    StreamProvider<List<WorkOccurrenceCoworkers>>(
      (ref) => ref.watch(workOccurrenceCoworkerRepositoryProvider).watchAll(),
    );

final scheduleImportHistoryRepositoryProvider =
    Provider<ScheduleImportHistoryRepository>(
      (ref) =>
          ScheduleImportHistoryRepository(ref.watch(scheduleDatabaseProvider)),
    );

final scheduleImportHistoryProvider =
    StreamProvider<List<ScheduleImportHistoryEntry>>(
      (ref) =>
          ref.watch(scheduleImportHistoryRepositoryProvider).watchEntries(),
    );

final workCodeLegendRepositoryProvider = Provider<WorkCodeLegendRepository>(
  (ref) => WorkCodeLegendRepository(ref.watch(scheduleDatabaseProvider)),
);

final workCodeLegendsProvider = StreamProvider(
  (ref) => ref.watch(workCodeLegendRepositoryProvider).watchItems(),
);

final supervisorRepositoryProvider = Provider<SupervisorRepository>(
  (ref) => SupervisorRepository(ref.watch(scheduleDatabaseProvider)),
);

final supervisorProfilesProvider = StreamProvider<List<SupervisorProfile>>(
  (ref) => ref.watch(supervisorRepositoryProvider).watchItems(),
);

final academicTermRepositoryProvider = Provider<AcademicTermRepository>(
  (ref) => AcademicTermRepository(ref.watch(scheduleDatabaseProvider)),
);

final academicTermsProvider = StreamProvider<List<AcademicTerm>>(
  (ref) => ref.watch(academicTermRepositoryProvider).watchItems(),
);

final preferencesRepositoryProvider = Provider<PreferencesRepository>(
  (ref) => PreferencesRepository(ref.watch(scheduleDatabaseProvider)),
);

final secureScreenBridgeProvider = Provider<SecureScreenBridge>(
  (ref) => const SecureScreenBridge(),
);

final openMeteoWeatherServiceProvider = Provider<OpenMeteoWeatherService>(
  (ref) => OpenMeteoWeatherService(),
);

final weatherRepositoryProvider = Provider<WeatherRepository>(
  (ref) => WeatherRepository(
    preferences: ref.watch(preferencesRepositoryProvider),
    service: ref.watch(openMeteoWeatherServiceProvider),
    followPlace: ref.watch(approximateWeatherLocationProvider).foregroundPlace,
  ),
);

// Progress carries no coordinates and belongs only to a single active read.
final weatherFixReadyProvider = NotifierProvider<WeatherFixReady, bool>(
  WeatherFixReady.new,
);

class WeatherFixReady extends Notifier<bool> {
  @override
  bool build() => false;

  void setReady(bool ready) => state = ready;
}

final weatherReadingProvider = FutureProvider.autoDispose<WeatherReading?>((
  ref,
) async {
  // Display and unrelated planner settings should never request another
  // device fix or replace an in-flight forecast for the same area.
  final query = await ref.watch(
    appPreferencesProvider.selectAsync(
      (value) => (
        enabled: value.weatherEnabled == true,
        follow: value.weatherFollowLocation,
        fixedArea: value.weatherFollowLocation
            ? null
            : value.weatherLocationJson,
      ),
    ),
  );
  if (!ref.mounted || !query.enabled) return null;
  ref.read(weatherFixReadyProvider.notifier).setReady(false);
  final transport = ForecastRequest();
  ref.onDispose(transport.cancel);
  // The native and HTTP layers also have shorter individual deadlines.
  // Expire ownership if a dependency never returns, including during a save.
  Future<WeatherReading?> bounded(Future<WeatherReading?> request) =>
      request.timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          transport.cancel();
          throw const WeatherUnavailableException();
        },
      );
  final preferences = AppPreferences(
    weatherEnabled: query.enabled,
    weatherFollowLocation: query.follow,
    weatherLocationJson: query.fixedArea,
  );
  if (preferences.weatherEnabled == true && preferences.weatherFollowLocation) {
    // The person may have moved. Show loading while checking the new area
    // instead of presenting the previous location as current on Today.
    // A request belongs to one foreground visit, even if the OS responds
    // after resume but before Riverpod has rebuilt the provider.
    var currentVisit = true;
    final listener = AppLifecycleListener(
      onInactive: () {
        currentVisit = false;
        transport.cancel();
      },
      onResume: () => ref.invalidateSelf(asReload: true),
    );
    ref.onDispose(() {
      currentVisit = false;
      listener.dispose();
    });
    return bounded(
      ref
          .read(weatherRepositoryProvider)
          .load(
            preferences,
            request: transport,
            onLocated: () =>
                ref.read(weatherFixReadyProvider.notifier).setReady(true),
            isForeground: () =>
                !transport.cancelled &&
                currentVisit &&
                ref.mounted &&
                WidgetsBinding.instance.lifecycleState ==
                    AppLifecycleState.resumed,
          ),
    );
  }
  // Interrupt only unfinished fixed-place reads. A brief interruption must
  // not force another forecast after a successful fetch.
  var loading = true;
  WeatherReading? fixedReading;
  final lifecycle = AppLifecycleListener(
    onInactive: () {
      if (loading) transport.cancel();
    },
    onResume: () {
      if (transport.cancelled || fixedReading?.expiredAt(DateTime.now()) == true) {
        ref.invalidateSelf(asReload: true);
      }
    },
  );
  ref.onDispose(lifecycle.dispose);
  if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    transport.cancel();
    return null;
  }
  try {
    final reading = await bounded(
      ref.read(weatherRepositoryProvider).load(
        preferences, request: transport,
        isCurrent: () => !transport.cancelled && ref.mounted,
      ),
    );
    if (reading == null || !ref.mounted || transport.cancelled) return null;
    fixedReading = reading;
    if (reading.isCached) {
      // A cache hit just before expiration cannot stay on screen indefinitely.
      final remaining = reading.fetchedAt
          .add(WeatherReading.maximumAge)
          .difference(DateTime.now());
      if (remaining <= Duration.zero) throw const WeatherUnavailableException();
      final expiry = Timer(remaining, () {
        if (ref.mounted) ref.invalidateSelf(asReload: true);
      });
      ref.onDispose(expiry.cancel);
    }
    return reading;
  } finally {
    loading = false;
  }
  // A denied location must wait for a new foreground refresh, not backoff retries.
}, retry: (_, _) => null);

final approximateWeatherLocationProvider = Provider(
  (ref) => const ApproximateWeatherLocationBridge(),
);

final appPreferencesProvider = FutureProvider<AppPreferences>(
  (ref) => ref.watch(preferencesRepositoryProvider).load(),
);

final scheduleModeTransitionProvider =
    NotifierProvider<ScheduleModeTransitionNotifier, ScheduleMode?>(
      ScheduleModeTransitionNotifier.new,
    );

class ScheduleModeTransitionNotifier extends Notifier<ScheduleMode?> {
  @override
  ScheduleMode? build() => null;

  void begin(ScheduleMode mode) => state = mode;

  void finishIfMatches(ScheduleMode mode) {
    if (state == mode) state = null;
  }
}

final widgetLaunchDestinationProvider = FutureProvider<String?>(
  (ref) => const WidgetLaunchDestinationBridge().getInitialDestination(),
);

final warmWidgetDestinationsProvider =
    StreamProvider.autoDispose<WidgetDestinationTap>(
      (ref) => const WidgetLaunchDestinationBridge().warmDestinations(),
    );

final deviceTimeZoneProvider = Provider<DeviceTimeZone>(
  (ref) => localDeviceTimeZone(),
);

final scheduleQueriesProvider = Provider<ScheduleQueries>(
  (ref) => ScheduleQueries(ref.watch(scheduleEngineProvider)),
);

final scheduleEngineProvider = Provider<ScheduleEngine>(
  (ref) => const ScheduleEngine(),
);

final dayAvailabilityProvider = Provider<DayAvailability>(
  (ref) => DayAvailability(ref.watch(scheduleEngineProvider)),
);

final deviceTimeZoneIdProvider = FutureProvider<String>(
  (ref) => ref.watch(deviceTimeZoneProvider).getLocalIanaId(),
);

// Session-only acknowledgement. Empty means the whole batch rolled back.
// Never persist a second copy of shift details or surface them in a notification.
final shiftRefreshNoticeProvider =
    NotifierProvider<ShiftRefreshNotice, Set<String>?>(ShiftRefreshNotice.new);

class ShiftRefreshNotice extends Notifier<Set<String>?> {
  @override
  Set<String>? build() => null;

  void show(Set<String> ids) => state = ids;
  void dismiss() => state = null;
}

final scheduleItemsProvider = StreamProvider<List<ScheduleItem>>(
  (ref) => ref
      .watch(scheduleRepositoryProvider)
      .watchItems(
        onShiftRefresh: (ids) {
          if (ref.mounted) {
            ref.read(shiftRefreshNoticeProvider.notifier).show(ids);
          }
        },
      ),
);

final widgetSnapshotStoreProvider = Provider<WidgetSnapshotStore>(
  (ref) => WidgetSnapshotStore(),
);

final widgetSnapshotPublisherProvider = Provider<WidgetSnapshotPublisher>(
  (ref) => WidgetSnapshotPublisher(
    queries: ref.watch(scheduleQueriesProvider),
    store: ref.watch(widgetSnapshotStoreProvider),
  ),
);

/// Publishes a fresh snapshot from persisted records before a completion flow
/// returns to the launcher. The ordinary provider below remains the passive
/// synchronization path while the app is open.
Future<void> refreshWidgetSnapshot(WidgetRef ref) async {
  if (kIsWeb) return;
  await ref.read(_committedWidgetRefreshProvider)();
}

// The streams signal readiness and changes. Their emissions can arrive in
// different frames, so only a single Drift read transaction supplies values.
final _committedWidgetRefreshProvider = Provider<Future<void> Function()>((
  ref,
) {
  final database = ref.watch(scheduleDatabaseProvider);
  final repository = ref.watch(scheduleRepositoryProvider);
  final overtimeRepository = ref.watch(workOvertimeRepositoryProvider);
  final sessionRepository = ref.watch(workSessionRepositoryProvider);
  final preferencesRepository = ref.watch(preferencesRepositoryProvider);
  final publisher = ref.watch(widgetSnapshotPublisherProvider);
  final zone = ref.watch(deviceTimeZoneProvider);
  return () async {
    final generation = publisher.store.reserveGeneration();
    String? deviceZone;
    try {
      deviceZone = await zone.getLocalIanaId().timeout(
        const Duration(seconds: 2),
      );
    } on Object {
      // Legacy platforms can still display the local-date snapshot.
    }
    if (publisher.store.superseded(generation)) return;
    final (
      items,
      overtimeAdjustments,
      workSessions,
      preferences,
    ) = await database.transaction(
      () async => (
        await repository.getItems(),
        await overtimeRepository.getAll(),
        await sessionRepository.getAll(),
        await preferencesRepository.load(),
      ),
    );
    await _publishWidgetSnapshot(
      publisher: publisher,
      generation: generation,
      deviceZone: deviceZone,
      items: items,
      now: DateTime.now(),
      overtimeAdjustments: overtimeAdjustments,
      workSessions: workSessions,
      preferences: preferences,
    );
  };
});

Future<void> _publishWidgetSnapshot({
  required String? deviceZone,
  required WidgetSnapshotPublisher publisher,
  int? generation,
  required Iterable<ScheduleItem> items,
  required DateTime now,
  required List<WorkOvertimeAdjustment> overtimeAdjustments,
  required List<WorkSession> workSessions,
  required AppPreferences? preferences,
}) => publisher.publish(
  items,
  now,
  generation: generation,
  deviceTimeZoneId: deviceZone,
  overtimeAdjustments: overtimeAdjustments,
  workSessions: workSessions,
  overtimeEmployerForItem: (item) => preferences?.overtimeEmployerFor(
    employer: item.employerName,
    title: item.title,
  ),
  overtimeThresholdForItem: (item) {
    final employer = preferences?.overtimeEmployerFor(
      employer: item.employerName,
      title: item.title,
    );
    return preferences?.overtimeThresholdForEmployer(employer);
  },
);

/// Keep the native widget projection current while the application is open.
/// The native widget's supported refresh cycle handles later time-based changes.
final widgetSnapshotSyncProvider = Provider<void>((ref) {
  if (kIsWeb) return;
  final refresh = ref.watch(_committedWidgetRefreshProvider);
  final items = ref.watch(scheduleItemsProvider).asData?.value;
  final overtimeAdjustments = ref
      .watch(workOvertimeAdjustmentsProvider)
      .asData
      ?.value;
  final workSessions = ref.watch(workSessionsProvider).asData?.value;
  final preferences = ref.watch(appPreferencesProvider).asData?.value;
  // Keep the last complete native snapshot while independent local sources
  // hydrate. Publishing an empty session list can briefly revive completed
  // work or omit actual hours on the launcher after a cold start.
  if (items == null ||
      overtimeAdjustments == null ||
      workSessions == null ||
      preferences == null) {
    return;
  }
  unawaited(
    refresh().catchError((Object error, StackTrace stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'widget snapshot synchronization',
        ),
      );
    }),
  );
});

final localReminderServiceProvider = Provider<LocalReminderService>(
  // Start redacted until persisted preferences load to avoid briefly queuing
  // sensitive alert text during startup.
  (ref) => LocalReminderService(
    hideSensitiveContent: true,
    onRefill: scheduleReminderRefill,
  ),
);

final reminderDestinationsProvider = StreamProvider<ReminderDestination>(
  (ref) => ref.watch(localReminderServiceProvider).destinations,
);

/// Reconciles Android's scheduled notifications with the local event database.
/// It also refreshes after returning from system notification settings.
final localReminderSyncProvider = Provider<void>((ref) {
  if (kIsWeb) return;
  final service = ref.watch(localReminderServiceProvider);
  // A recurring shift can be completed without starting a tracking session.
  final preferences = ref.watch(appPreferencesProvider).asData?.value;
  final sessions = ref.watch(workSessionsProvider).asData?.value;
  final adjustments = ref.watch(workOvertimeAdjustmentsProvider).asData?.value;
  final items = ref.watch(scheduleItemsProvider).asData?.value;
  if (preferences == null ||
      sessions == null ||
      adjustments == null ||
      items == null) {
    return;
  }
  configureReminderService(service, preferences, sessions, adjustments);
  bindReminderRefill(() => service.reconcile(items));
  ref.onDispose(() => bindReminderRefill(null));

  void refresh() {
    unawaited(
      service.reconcile(items).catchError((Object error, StackTrace stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'local reminder synchronization',
          ),
        );
      }),
    );
  }

  refresh();
  final lifecycle = AppLifecycleListener(onResume: refresh);
  ref.onDispose(lifecycle.dispose);
});
