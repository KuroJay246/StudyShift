import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../data/schedule_database.dart';
import 'dependencies.dart';

const _origin = String.fromEnvironment('STUDYSHIFT_USAGE_ORIGIN');
final _uri = Uri.tryParse(_origin);
final usageAvailable =
    kReleaseMode &&
    appFlavor == 'personal' &&
    _uri != null &&
    _uri!.scheme == 'https' &&
    _uri!.host.isNotEmpty &&
    _uri!.userInfo.isEmpty &&
    _uri!.path.isEmpty &&
    !_uri!.hasQuery &&
    !_uri!.hasFragment;

final usageCounterProvider = Provider((ref) {
  final counter = UsageCounter(ref.watch(scheduleDatabaseProvider), _post);
  final listener = AppLifecycleListener(onResume: counter.refresh);
  ref.onDispose(listener.dispose);
  ref.onDispose(counter.dispose);
  WidgetsBinding.instance.addPostFrameCallback((_) => counter.refresh());
  return counter;
});

final usageEnabledProvider = FutureProvider(
  (ref) => ref.watch(usageCounterProvider).enabled(),
);

final installationCounterProvider = Provider((ref) {
  final counter = UsageCounter(
    ref.watch(scheduleDatabaseProvider),
    (body) => _post(body, path: '/installed'),
    installedBuild: _installedBuild,
  );
  final listener = AppLifecycleListener(onResume: counter.refresh);
  ref.onDispose(listener.dispose);
  ref.onDispose(counter.dispose);
  WidgetsBinding.instance.addPostFrameCallback((_) => counter.refresh());
  return counter;
});

final installationEnabledProvider = FutureProvider(
  (ref) => ref.watch(installationCounterProvider).enabled(),
);

Future<String?> _installedBuild() async {
  const channel = MethodChannel('app.shiftstudy/app_version');
  final info = await channel.invokeMapMethod<String, dynamic>('getAppVersion');
  final code = info?['code'];
  final updated = info?['updated'];
  if (info?['packageName'] != 'app.shiftstudy.mobile' ||
      code is! int ||
      code <= 0 ||
      code > 999999 ||
      updated is! bool) {
    return null;
  }
  return code.toString().padLeft(6, '0') + (updated ? 'u' : 'i');
}

Future<bool> _post(String body, {String path = '/active'}) async {
  if (!usageAvailable) return false;
  final client = http.Client();
  try {
    final request = http.Request('POST', _uri!.resolve(path))
      ..followRedirects = false
      ..headers['Content-Type'] = 'text/plain'
      ..body = body;
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 5));
    return response.statusCode == 204;
  } finally {
    client.close();
  }
}

class UsageCounter {
  UsageCounter(
    this._db,
    this._send, {
    DateTime Function()? clock,
    this.installedBuild,
  }) : _clock = clock ?? DateTime.now;
  final ScheduleDatabase _db;
  final Future<bool> Function(String) _send;
  final DateTime Function() _clock;
  final Future<String?> Function()? installedBuild;
  String get _key =>
      installedBuild == null ? 'usage_month_opt_in' : 'usage_build_opt_in';
  static const _lastBuild = 'usage_build_reported';
  bool _disposed = false;
  bool _busy = false;
  int _generation = 0;
  DateTime? _retryAfter;

  void dispose() => _disposed = true;
  Future<bool> enabled() async =>
      (await _db.getPreferences()).containsKey(_key);

  Future<void> setEnabled(bool value) async {
    final generation = ++_generation;
    if (!value) {
      await _db.deletePreference(_key);
      return;
    }
    if (!await enabled() && generation == _generation) {
      await _db.setPreference(_key, 'yes');
    }
    _retryAfter = null;
  }

  Future<void> refresh() async {
    final now = _clock().toUtc();
    if (_disposed || _busy || (_retryAfter?.isAfter(now) ?? false)) return;
    _busy = true;
    final generation = _generation;
    final month = now.toIso8601String().substring(0, 7);
    try {
      final readBuild = installedBuild;
      if (readBuild != null && !await enabled()) return;
      final build = await readBuild?.call();
      if (readBuild != null && build == null) return;
      final prefix = build == null ? month : '$month:$build';
      final body = await _db.transaction<String?>(() async {
        final prefs = await _db.getPreferences();
        final value = prefs[_key];
        if (build != null && prefs[_lastBuild] == build) return null;
        if (value == null ||
            value == month ||
            _disposed ||
            generation != _generation) {
          return null;
        }
        if (value.startsWith('$prefix:') &&
            RegExp(r'^[0-9a-f]{32}$')
                .hasMatch(value.substring(prefix.length + 1))) {
          return value;
        }
        final random = Random.secure();
        final token = List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        // Never replay an ambiguous receipt after the server expires its monthly deduplication keys.
        if (build != null && value.contains(':$build:')) return null;
        final payload = '$prefix:$token';
        await _db.setPreference(_key, payload);
        return payload;
      });
      if (body == null || _disposed || generation != _generation) return;
      _retryAfter = now.add(const Duration(hours: 1));
      if (await _send(body) && !_disposed && generation == _generation) {
        await _db.transaction(() async {
          if ((await _db.getPreferences())[_key] == body) {
            if (build != null) await _db.setPreference(_lastBuild, build);
            await _db.setPreference(_key, build == null ? month : 'yes');
          }
        });
        _retryAfter = null;
      }
    } on Exception {
      // Offline use remains available. Retry only on a later foreground.
    } finally {
      _busy = false;
    }
  }
}
