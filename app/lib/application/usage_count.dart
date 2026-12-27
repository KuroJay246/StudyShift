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

Future<bool> _post(String body) async {
  if (!usageAvailable) return false;
  final client = http.Client();
  try {
    final request = http.Request('POST', _uri!.resolve('/active'))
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
  UsageCounter(this._db, this._send, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final ScheduleDatabase _db;
  final Future<bool> Function(String) _send;
  final DateTime Function() _clock;
  static const _key = 'usage_month_opt_in';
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
      final body = await _db.transaction<String?>(() async {
        final value = (await _db.getPreferences())[_key];
        if (value == null ||
            value == month ||
            _disposed ||
            generation != _generation) {
          return null;
        }
        if (value.startsWith('$month:') &&
            RegExp(r'^[0-9a-f]{32}$').hasMatch(value.substring(8))) {
          return value;
        }
        final random = Random.secure();
        final token = List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        final payload = '$month:$token';
        await _db.setPreference(_key, payload);
        return payload;
      });
      if (body == null || _disposed || generation != _generation) return;
      _retryAfter = now.add(const Duration(hours: 1));
      if (await _send(body) && !_disposed && generation == _generation) {
        await _db.transaction(() async {
          if ((await _db.getPreferences())[_key] == body) {
            await _db.setPreference(_key, month);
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
