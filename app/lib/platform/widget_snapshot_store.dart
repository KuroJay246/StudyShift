import 'package:flutter/services.dart';

/// Persists a compact schedule projection in app-private Android preferences.
/// Native Android widgets read this snapshot and never access Drift directly.
class WidgetSnapshotStore {
  WidgetSnapshotStore({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('app.shiftstudy/widget_snapshot');

  final MethodChannel _channel;
  // Matches the saveSnapshot channel's Kotlin String.length guard.
  static const maxCodeUnits = 64000;
  int _generation = 0;
  late Future<void> _latest;

  Future<void> save(String snapshotJson) =>
      _latest = _save(snapshotJson, ++_generation);

  Future<void> _save(String snapshotJson, int generation) async {
    if (snapshotJson.length > maxCodeUnits) {
      throw PlatformException(
        code: 'invalid_snapshot',
        message: 'The current widget schedule exceeds the Android size limit.',
      );
    }
    try {
      await _write(snapshotJson);
    } on PlatformException catch (error) {
      if (error.code != 'widget_refresh_failed' &&
          error.code != 'snapshot_write_failed') {
        rethrow;
      }
      // Retry a transient native failure once. A newer publication takes
      // precedence even when the earlier call failed after persisting.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (generation != _generation) return _latest;
      await _write(snapshotJson);
    }
  }

  Future<void> _write(String snapshotJson) async {
    final saved = await _channel.invokeMethod<bool>(
      'saveSnapshot',
      snapshotJson,
    );
    if (saved != true) {
      throw PlatformException(
        code: 'snapshot_not_saved',
        message:
            'Android could not persist the latest widget schedule snapshot.',
      );
    }
  }
}
