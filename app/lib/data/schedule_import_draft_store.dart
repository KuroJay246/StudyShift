import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../platform/web_browser_adapter.dart';
import 'roster_draft_codec_stub.dart'
    if (dart.library.io) 'roster_draft_codec_io.dart' as codec;

enum ScheduleImportDraftLoadStatus {
  none,
  available,
  invalidRetained,
  unsupportedRetained,
}

class ScheduleImportDraftLoadResult {
  const ScheduleImportDraftLoadResult(this.status, {this.state});

  final ScheduleImportDraftLoadStatus status;
  final Map<String, Object?>? state;
}

/// Stores one small, app-private Smart Import checkpoint outside schedule
/// preferences so it is not included in manual backups or calendar exports.
class ScheduleImportDraftStore {
  const ScheduleImportDraftStore({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('app.shiftstudy/import_draft');

  static const formatVersion = 1;
  static const maximumBytes = 2 * 1024 * 1024;
  static const _webDraftKey = 'studyshift.web.preview.import-draft.v1';

  final MethodChannel _channel;

  // The platform has one draft slot shared by successive import pages.
  // A failed operation reports to its caller without blocking later cleanup.
  static Future<void>? _tail;

  static Future<T> _ordered<T>(Future<T> Function() operation) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    try {
      if (previous != null) await previous;
      return await operation();
    } finally {
      if (identical(_tail, done.future)) _tail = null;
      done.complete();
    }
  }

  Future<void> save(Map<String, Object?> state) async {
    final encoded = jsonEncode({'version': formatVersion, 'state': state});
    final size = utf8.encode(encoded).length;
    if (size > maximumBytes && !kIsWeb && size <= 4 * maximumBytes &&
        state['rosterDetection'] is Map) {
      // Queue before compression so a later clear always wins. Pass an
      // immutable snapshot across the isolate boundary.
      await _ordered(() async {
        final compact = await compute(codec.packRosterDraft, encoded);
        if (utf8.encode(compact).length > maximumBytes) {
          throw const FormatException('This import is too large to save for later.');
        }
        await _saveEncoded(compact);
      });
      return;
    }
    if (size > maximumBytes) {
      throw const FormatException(
        'This import is too large to save for later. Keep it open and finish or discard it.',
      );
    }
    // Encode before waiting so later edits cannot change this checkpoint.
    await _ordered(() => _saveEncoded(encoded));
  }

  Future<void> _saveEncoded(String encoded) async {
    if (kIsWeb) {
      final previousSource = _sourceUriFrom(
        WebBrowserAdapter.readLocalValue(_webDraftKey),
      );
      if (!WebBrowserAdapter.writeLocalValue(_webDraftKey, encoded)) {
        throw const FormatException(
          'The browser could not save this import draft. Check available site storage and try again.',
        );
      }
      final nextSource = _sourceUriFrom(encoded);
      if (previousSource != null && previousSource != nextSource) {
        WebBrowserAdapter.removeRetainedImportFile(previousSource);
      }
      return;
    }
    final saved = await _channel.invokeMethod<bool>('save', encoded);
    if (saved != true) {
      throw const FormatException('The import draft could not be saved.');
    }
  }

  Future<ScheduleImportDraftLoadResult> load() async {
    // Wait for earlier writes without holding up cleanup on a slow read.
    final pending = _tail;
    if (pending != null) await pending;
    final encoded = kIsWeb
        ? WebBrowserAdapter.readLocalValue(_webDraftKey)
        : await _channel.invokeMethod<String?>('load');
    if (encoded == null || encoded.isEmpty) {
      return const ScheduleImportDraftLoadResult(
        ScheduleImportDraftLoadStatus.none,
      );
    }
    try {
      if (Uint8List.fromList(utf8.encode(encoded)).length > maximumBytes) {
        return const ScheduleImportDraftLoadResult(
          ScheduleImportDraftLoadStatus.invalidRetained,
        );
      }
      final decoded = jsonDecode(encoded);
      if (decoded is! Map) throw const FormatException();
      final compressed = !kIsWeb && decoded['version'] == 2 &&
          decoded['encoding'] == 'roster-gzip-v1';
      if (!compressed && decoded['version'] != formatVersion) {
        return const ScheduleImportDraftLoadResult(
          ScheduleImportDraftLoadStatus.unsupportedRetained,
        );
      }
      final state = decoded['state'];
      if (state is! Map || state.keys.any((key) => key is! String)) {
        throw const FormatException();
      }
      if (compressed) {
        final packed = state['rosterDetection'];
        if (packed is! String) throw const FormatException();
        state['rosterDetection'] = await compute(codec.unpackRosterDraft, packed);
      }
      return ScheduleImportDraftLoadResult(
        ScheduleImportDraftLoadStatus.available,
        state: Map<String, Object?>.from(state),
      );
    } on FormatException {
      return const ScheduleImportDraftLoadResult(
        ScheduleImportDraftLoadStatus.invalidRetained,
      );
    }
  }

  Future<void> clear() => _ordered(_clear);

  Future<void> _clear() async {
    if (kIsWeb) {
      final encoded = WebBrowserAdapter.readLocalValue(_webDraftKey);
      if (!WebBrowserAdapter.removeLocalValue(_webDraftKey)) {
        throw const FormatException(
          'The browser could not remove this import draft.',
        );
      }
      final sourceUri = _sourceUriFrom(encoded);
      if (sourceUri != null) {
        WebBrowserAdapter.removeRetainedImportFile(sourceUri);
      }
      return;
    }
    if (await _channel.invokeMethod<bool>('clear') != true) {
      throw const FormatException('The import draft could not be cleared.');
    }
  }

  String? _sourceUriFrom(String? encoded) {
    if (encoded == null || encoded.isEmpty) return null;
    try {
      final envelope = jsonDecode(encoded);
      if (envelope is! Map || envelope['state'] is! Map) return null;
      final sourceUri = (envelope['state'] as Map)['pendingTableSourceUri'];
      return sourceUri is String && sourceUri.isNotEmpty ? sourceUri : null;
    } on FormatException {
      return null;
    }
  }
}
