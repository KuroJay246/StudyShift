import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../application/dependencies.dart';
import '../../data/open_meteo_weather_service.dart';
import '../../data/preferences_repository.dart';
import '../../data/weather_repository.dart';
import '../../platform/approximate_location_bridge.dart' show InvalidWeatherFix;
import '../design/studyshift_spacing.dart';
import '../schedule_format.dart';
import '../widgets/settings_list.dart';
import '../weather_condition_icon.dart';

class WeatherSettingsPage extends ConsumerStatefulWidget {
  const WeatherSettingsPage({super.key, this.clock});

  final DateTime Function()? clock;

  @override
  ConsumerState<WeatherSettingsPage> createState() =>
      _WeatherSettingsPageState();
}

class _WeatherSettingsPageState extends ConsumerState<WeatherSettingsPage> {
  final _searchController = TextEditingController();
  final _pageController = ScrollController();
  final _firstPlaceResultKey = GlobalKey();
  List<WeatherPlace> _places = const [];
  Object? _activeSearch;
  bool get _searching => _activeSearch != null;
  bool _saving = false;
  bool _locating = false;
  String? _message;
  String? _oneTimeError;
  bool _permissionDenied = false;
  bool _retryFollow = false;
  AppLifecycleListener? _permissionReturn;

  Future<void> _checkPermissionOnReturn() async {
    _permissionReturn?.dispose();
    _permissionReturn = null;
    final denial = _oneTimeError;
    if (!_permissionDenied || denial == null) return;
    try {
      final allowed = await ref
          .read(approximateWeatherLocationProvider)
          .hasPermission();
      if (!mounted || allowed != true || _oneTimeError != denial) return;
      // A grant removes the warning. A new lookup still needs a user action.
      setState(() {
        _permissionDenied = false;
        _oneTimeError = null;
      });
    } on PlatformException {
      // Keep the recovery action available if Android cannot report access.
    }
  }

  Future<void> _openAppSettings() async {
    if (_permissionDenied && _oneTimeError != null) {
      _permissionReturn?.dispose();
      _permissionReturn = AppLifecycleListener(
        onResume: _checkPermissionOnReturn,
      );
    }
    final opened = await ref
        .read(approximateWeatherLocationProvider)
        .openAppSettings();
    if (!mounted) return;
    if (!opened) {
      _permissionReturn?.dispose();
      _permissionReturn = null;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'In Android settings, find StudyShift and choose Permissions → Location.',
          ),
        ),
      );
    }
  }

  Widget _settingsLink() => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(
      onPressed: _saving ? null : _openAppSettings,
      icon: const Icon(Icons.settings_outlined),
      label: const Text('Open app settings'),
    ),
  );

  @override
  void dispose() {
    _permissionReturn?.dispose();
    _searchController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  String? _locationGuidance(Object? error) {
    if (error is InvalidWeatherFix) {
      return 'The device returned an invalid location. Retry or choose a place.';
    }
    if (error is! PlatformException) return null;
    return switch (error.code) {
      'location_permission_denied' => 'Allow approximate location for StudyShift in Android settings, then refresh.',
      'location_disabled' =>
        'Location is off. Turn it on and refresh, or choose a fixed place.',
      'location_timeout' =>
        'Location check timed out. If Location is on, refresh with StudyShift '
            'open or choose a fixed place.',
      'location_unavailable' =>
        'Check that Location is on, then refresh or choose a place.',
      'location_interrupted' =>
        'Location check interrupted. Keep StudyShift open and refresh.',
      'location_request_in_progress' =>
        'Wait for the current location check to finish, then refresh.',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appPreferencesProvider);
    final preferences = settings.hasError ? null : settings.value;
    if (preferences == null) {
      return SettingsReadStatus.page(
        title: 'Local weather',
        loading: settings.isLoading,
        onRetry: () => ref.invalidate(appPreferencesProvider),
      );
    }
    final enabled = preferences.weatherEnabled == true;
    final locationJson = preferences.weatherLocationJson;
    final following = enabled && preferences.weatherFollowLocation == true;
    final savedPlaces = weatherPlacesFor(preferences);
    final reading = enabled && (following || locationJson != null)
        ? ref.watch(weatherReadingProvider)
        : null;
    final location = following
        ? reading?.asData?.value?.place
        : _decodeSavedLocation(locationJson);
    final forecast = reading?.isLoading == true ? null : reading?.asData?.value;
    final loadingForecast = following && reading?.isLoading == true;
    final checkingArea = loadingForecast && !ref.watch(weatherFixReadyProvider);
    // A new follow attempt supersedes an earlier one-time lookup error.
    // Search and save errors belong to separate actions and must survive.
    if (following) {
      ref.listen(weatherReadingProvider, (_, next) {
        if (next.isLoading && _oneTimeError != null) {
          setState(() => _oneTimeError = null);
        }
      });
    }
    final message = _message ?? _oneTimeError;
    final locationGuidance = following && !loadingForecast
        ? _locationGuidance(reading?.error)
        : null;
    final deniedWhileFollowing = switch (reading?.error) {
      PlatformException(code: 'location_permission_denied') =>
        following && !loadingForecast,
      _ => false,
    };
    final areaUnavailable = following
        ? locationGuidance != null
        : location == null;

    return Scaffold(
      appBar: AppBar(title: const Text('Local weather')),
      body: ListView(
        controller: _pageController,
        padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin).copyWith(
          bottom:
              StudyShiftSpacing.pageMargin +
              MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Text(
            'Set the area for today’s forecast',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: SwitchListTile.adaptive(
              title: const Text('Show weather on Today'),
              value: enabled,
              onChanged: _saving
                  ? null
                  : (value) => _savePreference(
                      (repository) => repository.setWeatherEnabled(value),
                      'Could not change weather. Try again.',
                      clearLocationError: true,
                    ),
            ),
          ),
          if (enabled && reading != null) ...[
            const SizedBox(height: 8),
            reading.when(
              skipLoadingOnRefresh: false,
              loading: () => const _WeatherPreviewLoading(),
              error: (_, _) => _WeatherPreviewUnavailable(
                message:
                    locationGuidance ??
                    'Check your connection, then refresh the forecast.',
              ),
              data: (value) => value == null
                  ? const _WeatherPreviewUnavailable()
                  : _WeatherTodayPreview(
                      now: widget.clock?.call() ?? DateTime.now(),
                      reading: value,
                      preferences: preferences,
                    ),
            ),
          ],
          if (deniedWhileFollowing) _settingsLink(),
          const SizedBox(height: 20),
          _sectionHeading(context, 'Location'),
          Card(
            key: const ValueKey('weather-current-area'),
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(
                checkingArea
                    ? Icons.location_searching_rounded
                    : areaUnavailable
                    ? Icons.location_off_outlined
                    : Icons.location_on_outlined,
              ),
              title: const Text('Forecast area'),
              trailing: reading == null
                  ? null
                  : IconButton(
                      tooltip: 'Refresh forecast',
                      onPressed: _saving || reading.isLoading
                          ? null
                          : () => ref.invalidate(
                              weatherReadingProvider,
                              asReload: following,
                            ),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
              subtitle: following
                  ? Text(
                      checkingArea
                          ? 'Checking your area…'
                          : loadingForecast
                          ? 'Area found · Fetching weather…'
                          : areaUnavailable
                          ? 'Current area unavailable'
                          : location?.label ?? 'Forecast unavailable',
                    )
                  : location == null
                  ? const Text('No area selected')
                  : Text(
                      location.name == 'Current area'
                          ? 'Approximate location'
                          : location.label.trim().isEmpty
                          ? location.name
                          : location.label,
                    ),
            ),
          ),
          if (forecast case final value?) ...[
            const SizedBox(height: 12),
            Text(
              formatForecastTimestamp(
                context,
                value.fetchedAt,
                use24Hour: preferenceUses24Hour(preferences, context),
                cached: value.isCached,
              ),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          const SizedBox(height: 8),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.my_location_rounded),
                  title: const Text('Use my location'),
                  subtitle: const Text(
                    'Use your approximate location once. The area stays fixed until you change it.',
                  ),
                  trailing: _locating
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.chevron_right_rounded),
                  enabled: !_saving && !checkingArea,
                  onTap: _saving || checkingArea ? null : _useCurrentLocation,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.search_rounded),
                  title: const Text('Search for a place'),
                  subtitle: const Text('Search by town or city'),
                  trailing: const Icon(Icons.add_rounded),
                  onTap: _saving || _searching ? null : _search,
                ),
                const Divider(height: 1),
                SwitchListTile.adaptive(
                  title: const Text('Follow my location'),
                  subtitle: const Text(
                    'Check your approximate area when you return to Today or refresh. Choosing a fixed place stops following.',
                  ),
                  value: following,
                  onChanged: _saving ? null : _setFollowing,
                ),
              ],
            ),
          ),
          if (message != null) ...[
            const SizedBox(height: 8),
            Text(
              message,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (_oneTimeError != null && !_permissionDenied && _message == null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
                onPressed: _saving || checkingArea
                    ? null
                    : _retryFollow
                    ? () => _setFollowing(true)
                    : _useCurrentLocation,
              ),
            ),
          if (!deniedWhileFollowing &&
              _oneTimeError != null &&
              _permissionDenied)
            _settingsLink(),
          if (savedPlaces.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Saved places',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            RadioGroup<String>(
              groupValue: following || location == null
                  ? null
                  : _placeKey(location),
              onChanged: (key) {
                if (_saving || key == null) return;
                final selected = savedPlaces.where(
                  (place) => _placeKey(place) == key,
                );
                if (selected.isNotEmpty) {
                  _activatePlace(selected.first);
                }
              },
              child: Column(
                children: [
                  for (var index = 0; index < savedPlaces.length; index++) ...[
                    if (index > 0) const SizedBox(height: 8),
                    Card(
                      key: ValueKey(
                        'weather-saved-place-${_placeKey(savedPlaces[index])}',
                      ),
                      margin: EdgeInsets.zero,
                      child: RadioListTile<String>(
                        value: _placeKey(savedPlaces[index]),
                        title: Text(savedPlaces[index].name),
                        subtitle:
                            savedPlaces[index].label == savedPlaces[index].name
                            ? null
                            : Text(
                                savedPlaces[index].label.startsWith(
                                      '${savedPlaces[index].name}, ',
                                    )
                                    ? savedPlaces[index].label.substring(
                                        savedPlaces[index].name.length + 2,
                                      )
                                    : savedPlaces[index].label,
                              ),
                        secondary: IconButton(
                          tooltip: 'Remove ${savedPlaces[index].name}',
                          onPressed: _saving
                              ? null
                              : () => _removeSavedPlace(savedPlaces[index]),
                          icon: const Icon(Icons.remove_circle_outline_rounded),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (_searching) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            const Text('Searching places…'),
          ],
          if (_places.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Choose the matching place',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (var index = 0; index < _places.length; index++) ...[
              if (index > 0) const SizedBox(height: 8),
              Card(
                key: index == 0 ? _firstPlaceResultKey : null,
                margin: EdgeInsets.zero,
                child: ListTile(
                  title: Text(_places[index].name),
                  subtitle: Text(_places[index].label),
                  trailing: const Icon(Icons.add_location_alt_outlined),
                  onTap: _saving ? null : () => _selectPlace(_places[index]),
                ),
              ),
            ],
          ],
          const SizedBox(height: 20),
          _sectionHeading(context, 'Display options'),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                _metricSwitch(
                  'Temperature',
                  WeatherMetric.temperature,
                  preferences.showWeatherTemperature,
                ),
                const Divider(height: 1, indent: 56),
                _metricSwitch(
                  'Location & condition',
                  WeatherMetric.locationAndCondition,
                  preferences.showWeatherLocationAndCondition,
                ),
                const Divider(height: 1, indent: 56),
                _metricSwitch(
                  'Feels-like temperature',
                  WeatherMetric.feelsLike,
                  preferences.showWeatherFeelsLike,
                ),
                const Divider(height: 1, indent: 56),
                _metricSwitch(
                  'Rain chance',
                  WeatherMetric.rainChance,
                  preferences.showWeatherRainChance,
                ),
                const Divider(height: 1, indent: 56),
                _metricSwitch(
                  'Wind speed',
                  WeatherMetric.windSpeed,
                  preferences.showWeatherWindSpeed,
                ),
                const Divider(height: 1, indent: 56),
                _metricSwitch(
                  'Wind direction',
                  WeatherMetric.windDirection,
                  preferences.showWeatherWindDirection,
                ),
                const Divider(height: 1, indent: 56),
                _metricSwitch(
                  'Humidity',
                  WeatherMetric.humidity,
                  preferences.showWeatherHumidity,
                ),
                const Divider(height: 1, indent: 56),
                _metricSwitch(
                  'UV index',
                  WeatherMetric.uvIndex,
                  preferences.showWeatherUvIndex,
                ),
                const Divider(height: 1, indent: 56),
                _metricSwitch(
                  'Hourly forecast',
                  WeatherMetric.hourly,
                  preferences.showWeatherHourly,
                ),
                const Divider(height: 1, indent: 56),
                _metricSwitch(
                  'Daily forecast',
                  WeatherMetric.daily,
                  preferences.showWeatherDaily,
                ),
                const Divider(height: 1, indent: 56),
                _metricSwitch(
                  'Sunrise & sunset',
                  WeatherMetric.sunriseSunset,
                  preferences.showWeatherSunriseSunset,
                ),
                const Divider(height: 1, indent: 56),
                _metricSwitch(
                  'Last updated time',
                  WeatherMetric.lastUpdated,
                  preferences.showWeatherLastUpdated,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text('Layout', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final labelSize = MediaQuery.textScalerOf(context).scale(14);
              final stacked = constraints.maxWidth / 2 < 48 + 6 * labelSize;
              return SegmentedButton<WeatherLayout>(
                direction: stacked ? Axis.vertical : Axis.horizontal,
                segments: const [
                  ButtonSegment(
                    value: WeatherLayout.compact,
                    label: Text('Compact'),
                    icon: Icon(Icons.view_agenda_outlined),
                  ),
                  ButtonSegment(
                    value: WeatherLayout.moreDetails,
                    label: Text('More details'),
                    icon: Icon(Icons.view_agenda_rounded),
                  ),
                ],
                selected: {preferences.effectiveWeatherLayout},
                onSelectionChanged: _saving
                    ? null
                    : (selection) => _setLayout(selection.single),
              );
            },
          ),
          const SizedBox(height: 24),
          Text(
            'Weather data by Open-Meteo · open-meteo.com · CC BY 4.0',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Text(
            'Forecasts are informational and may be delayed or unavailable. '
            'Do not use them as airport or operational safety guidance.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  // A saved choice, a device lookup or a new query supersedes old results.
  // A slow response must not scroll away from the newly selected forecast.
  void _discardSearch() {
    _activeSearch = null;
    _places = const [];
  }

  Future<void> _search() async {
    final entered = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.location_searching_rounded),
        title: const Text('Choose a town or city'),
        content: TextField(
          controller: _searchController,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            labelText: 'Town or city',
            hintText: 'For example, Bridgetown',
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, _searchController.text.trim()),
            child: const Text('Search'),
          ),
        ],
      ),
    );
    if (entered == null || !mounted) return;
    _oneTimeError = null;
    _discardSearch();
    if (entered.length < 2) {
      setState(() => _message = 'Enter at least two characters.');
      return;
    }
    final request = Object();
    setState(() {
      _activeSearch = request;
      _message = null;
    });
    try {
      final results = await ref
          .read(openMeteoWeatherServiceProvider)
          .searchPlaces(entered);
      if (!mounted || _activeSearch != request) return;
      setState(() {
        _places = results;
        _message = results.isEmpty ? 'No matching places found.' : null;
      });
      if (results.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final resultContext = _firstPlaceResultKey.currentContext;
          if (resultContext != null && mounted && identical(_places, results)) {
            Scrollable.ensureVisible(
              resultContext,
              alignment: 0.16,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
            );
          }
        });
      }
    } on Object {
      if (!mounted || _activeSearch != request) return;
      setState(
        () => _message = 'Places could not be searched. Try again later.',
      );
    } finally {
      if (mounted && _activeSearch == request) {
        setState(() => _activeSearch = null);
      }
    }
  }

  Future<void> _selectPlace(WeatherPlace place) async {
    if (_saving) return;
    await _savePlace(place);
  }

  static const _locationInterrupted =
      'Location check interrupted. Keep StudyShift open and try again.';

  Future<void> _savePlace(WeatherPlace place, {bool fromDevice = false}) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _saving = true;
      _message = null;
      _oneTimeError = null;
    });
    // Start watching only after the permission dialog and fix. A phone can
    // also leave the app during the preference read, before activation.
    final state = WidgetsBinding.instance.lifecycleState;
    var interrupted = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    final visit = fromDevice
        ? AppLifecycleListener(
            onHide: () => interrupted = true,
            onPause: () => interrupted = true,
          )
        : null;
    try {
      final repository = scope.read(preferencesRepositoryProvider);
      final previous = await repository.load();
      if (fromDevice && (!mounted || interrupted)) {
        if (mounted) setState(() => _oneTimeError = _locationInterrupted);
        return;
      }
      final places = weatherPlacesFor(previous);
      final fixedArea = jsonEncode(encodeWeatherPlace(place));
      final next = [
        for (final saved in places)
          if (_placeKey(saved) != _placeKey(place)) saved,
        place,
      ];
      await repository.activateWeatherPlace(
        fixedArea,
        savedPlaces: jsonEncode(next.map(encodeWeatherPlace).toList()),
      );
      scope.invalidate(appPreferencesProvider);
      // Picking the same area again is an explicit retry, even when the
      // stored location has not changed. Don't restart a pending fetch.
      if (previous.weatherEnabled == true &&
          !previous.weatherFollowLocation &&
          previous.weatherLocationJson == fixedArea &&
          !scope.read(weatherReadingProvider).isLoading) {
        scope.invalidate(weatherReadingProvider);
      }
      if (mounted) {
        setState(() => _places = const []);
        await _showForecast();
      }
    } on Object {
      if (mounted) {
        setState(() => _message = 'The weather place could not be saved.');
      }
    } finally {
      visit?.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _showForecast() async {
    if (!_pageController.hasClients) return;
    await _pageController.animateTo(
      0,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _setFollowing(bool follow) async {
    if (follow) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Follow your approximate location?'),
          content: const Text(
            'When StudyShift opens or weather refreshes in the foreground, '
            'approximate coordinates go to Open-Meteo for the forecast. '
            'Android may use a geocoding service to name the area. '
            'StudyShift keeps no location history. Your saved places stay fixed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Follow location'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() {
      _saving = true;
      _discardSearch();
      _message = null;
      _oneTimeError = null;
    });
    try {
      final scope = ProviderScope.containerOf(context, listen: false);
      final repository = scope.read(preferencesRepositoryProvider);
      if (follow) {
        await ref
            .read(approximateWeatherLocationProvider)
            .requestFollowPermission();
        if (!mounted) return;
        await repository.startFollowingWeather();
      } else {
        await repository.setWeatherFollowLocation(false);
      }
      scope.invalidate(appPreferencesProvider);
      if (mounted && follow) await _showForecast();
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _permissionDenied = error.code == 'location_permission_denied';
          _retryFollow = follow;
          _oneTimeError = _permissionDenied
              ? 'Allow approximate location in Android settings or choose a fixed place.'
              : _locationGuidance(error) ??
                    'Could not change location following.';
        });
      }
    } on Object {
      if (mounted) {
        setState(() => _message = 'Could not change location following.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _useCurrentLocation() async {
    final use = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.my_location_rounded),
        title: const Text('Use approximate location?'),
        content: const Text(
          'One-time approximate location for this forecast. Coordinates go to '
          'Open-Meteo; Android may use a geocoding service to name the area. '
          'No background tracking.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Use location'),
          ),
        ],
      ),
    );
    if (use != true || !mounted) return;
    setState(() {
      _saving = true;
      _locating = true;
      _discardSearch();
      _message = null;
      _oneTimeError = null;
      _retryFollow = false;
      _permissionDenied = false;
    });
    try {
      final place = await ref
          .read(approximateWeatherLocationProvider)
          .currentPlace();
      if (!mounted) return;
      await _savePlace(place, fromDevice: true);
    } on PlatformException catch (error) {
      if (mounted) {
        final message = switch (error.code) {
          'location_permission_denied' =>
            'Approximate location permission was denied. '
                'You can choose a place manually.',
          'location_interrupted' => _locationInterrupted,
          'location_disabled' => _locationGuidance(error)!,
          'location_unavailable' || 'location_timeout' =>
            'The device could not get a location fix. Check Location is on, '
                'or choose a place manually.',
          _ =>
            'Could not use the device location. Choose a place manually '
                'or try again.',
        };
        setState(() {
          _permissionDenied = error.code == 'location_permission_denied';
          _oneTimeError = message;
        });
      }
    } on MissingPluginException {
      if (mounted) {
        setState(() {
          _permissionDenied = false;
          _oneTimeError =
              'Device location is unavailable. Choose a place manually.';
        });
      }
    } on FormatException {
      if (mounted) {
        setState(() {
          _permissionDenied = false;
          _oneTimeError =
              'The device returned an invalid location. '
              'You can choose a place manually.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _locating = false;
        });
      }
    }
  }

  Future<void> _savePreference(
    Future<void> Function(PreferencesRepository repository) write,
    String failure, {
    bool clearLocationError = false,
  }) async {
    if (_saving) return;
    final scope = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _saving = true;
      _message = null;
      if (clearLocationError) {
        _oneTimeError = null;
        _discardSearch();
      }
    });
    try {
      await write(scope.read(preferencesRepositoryProvider));
      // A committed change must reach Today even after this route closes.
      scope.invalidate(appPreferencesProvider);
    } on Object {
      if (mounted) setState(() => _message = failure);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _activatePlace(WeatherPlace place) => _savePreference(
    (repository) =>
        repository.activateWeatherPlace(jsonEncode(encodeWeatherPlace(place))),
    'That place could not be selected.',
    clearLocationError: true,
  );

  Future<void> _removeSavedPlace(WeatherPlace place) => _savePreference(
    (_) => ref.read(weatherRepositoryProvider).removeSavedPlace(place),
    'The saved place could not be removed.',
  );

  Future<void> _setMetric(WeatherMetric metric, bool value) => _savePreference(
    (repository) => repository.setWeatherMetric(metric, value),
    'The weather option could not be saved.',
  );

  Future<void> _setLayout(WeatherLayout value) => _savePreference(
    (repository) => repository.setWeatherLayout(value),
    'The weather option could not be saved.',
  );

  Widget _metricSwitch(String title, WeatherMetric metric, bool value) =>
      SwitchListTile.adaptive(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        title: Text(title),
        value: value,
        onChanged: _saving ? null : (next) => _setMetric(metric, next),
      );

  Widget _sectionHeading(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  String _placeKey(WeatherPlace place) =>
      '${place.latitude.toStringAsFixed(4)},${place.longitude.toStringAsFixed(4)}';

  WeatherPlace? _decodeSavedLocation(String? json) {
    if (json == null) return null;
    try {
      return decodeWeatherPlace(jsonDecode(json));
    } on FormatException {
      return null;
    }
  }
}

class _WeatherTodayPreview extends StatelessWidget {
  const _WeatherTodayPreview({
    required this.now,
    required this.reading,
    required this.preferences,
  });

  final DateTime now;
  final WeatherReading reading;
  final AppPreferences preferences;

  @override
  Widget build(BuildContext context) {
    final weather = reading.snapshot;
    final clock = weather.localClockAt(now);
    final daylight = weather.daylightAt(now);
    final secondary = '${reading.place.name} · ${weatherDescription(weather.weatherCode)}';
    final details = weatherMetrics(
      reading, preferences, use24Hour: preferenceUses24Hour(preferences, context),
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Today preview',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              overflowAlignment: OverflowBarAlignment.start,
              spacing: 8,
              overflowSpacing: 4,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      greetingForWeather(
                        localHour: clock.hour,
                        isDay: daylight,
                      ),
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    if (preferences.showWeatherLocationAndCondition &&
                        preferences.effectiveWeatherLayout ==
                        WeatherLayout.moreDetails)
                      Text(
                        secondary,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    WeatherConditionIcon(
                      code: weather.weatherCode,
                      isDay: daylight ?? (clock.hour >= 6 && clock.hour < 18),
                      windSpeedKmh: weather.windSpeedKmh,
                      size: 28,
                    ),
                    if (preferences.showWeatherTemperature) ...[
                    const SizedBox(width: 8),
                    Text(
                      '${weather.temperatureC.round()}°',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    ],
                  ],
                ),
              ],
            ),
            if (preferences.showWeatherLocationAndCondition &&
                preferences.effectiveWeatherLayout == WeatherLayout.compact)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  secondary,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (preferences.effectiveWeatherLayout ==
                    WeatherLayout.moreDetails &&
                details.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                details.join('  ·  '),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (reading.isCached)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${reading.savedAgeAt(now)} · may be out of date',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WeatherPreviewLoading extends StatelessWidget {
  const _WeatherPreviewLoading();

  @override
  Widget build(BuildContext context) => const Card(
    child: ListTile(
      leading: SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator.adaptive(strokeWidth: 2),
      ),
      title: Text('Today preview'),
      subtitle: Text('Loading your local forecast…'),
    ),
  );
}

class _WeatherPreviewUnavailable extends StatelessWidget {
  const _WeatherPreviewUnavailable({
    this.message = 'Weather is unavailable. Try refreshing later.',
  });

  final String message;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const Icon(Icons.cloud_off_outlined),
      title: const Text('Today preview'),
      subtitle: Semantics(liveRegion: true, child: Text(message)),
      subtitleTextStyle: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

String weatherDescription(int code) => switch (code) {
  0 => 'Clear sky',
  1 => 'Mainly clear',
  2 => 'Partly cloudy',
  3 => 'Overcast',
  45 || 48 => 'Foggy',
  51 || 53 || 55 => 'Drizzle',
  56 || 57 => 'Freezing drizzle',
  61 || 63 || 65 => 'Rain',
  66 || 67 => 'Freezing rain',
  71 || 73 || 75 || 77 => 'Snow',
  80 || 81 || 82 => 'Rain showers',
  85 || 86 => 'Snow showers',
  95 || 96 || 99 => 'Thunderstorms',
  _ => 'Conditions unavailable',
};
