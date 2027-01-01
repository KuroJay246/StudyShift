import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../domain/schedule.dart';
import 'local_reminders.dart';

/// Taps are events. Two taps on the same widget must each reach the shell
/// even if Riverpod has already seen that destination name.
class WidgetDestinationTap {
  WidgetDestinationTap(this.destination, [this.occurrence]);
  final String destination;
  final ReminderDestination? occurrence;
  bool _cancelled = false;
  bool get isCancelled => _cancelled;

  /// An interrupted editor can decline this request without affecting later taps.
  void cancel() => _cancelled = true;

  // The widget header sends a bare tab. A row adds the original civil date
  // and opaque item ID (which can itself contain delimiters).
  static final _row = RegExp(
    r'^event/(today|week|work|study|plans)/(\d{4})-(\d{2})-(\d{2})/([^\x00-\x1f]+)$',
  );

  static WidgetDestinationTap? parse(String? value) {
    if (value == null) return null;
    if (const {'today', 'week', 'work', 'study', 'plans'}.contains(value)) {
      return WidgetDestinationTap(value);
    }
    final match = _row.firstMatch(value);
    if (match == null || match[5]!.trim().isEmpty) return null;
    final date = CivilDate(
      int.parse(match[2]!),
      int.parse(match[3]!),
      int.parse(match[4]!),
    );
    if (!date.isValid) return null;
    return WidgetDestinationTap(
      match[1]!,
      ReminderDestination(itemId: match[5]!, occurrenceDate: date),
    );
  }
}

/// Reads the destination passed by a native Android schedule widget tap.
class WidgetLaunchDestinationBridge {
  const WidgetLaunchDestinationBridge();

  static const MethodChannel _channel = MethodChannel('app.shiftstudy/widget');

  static String? _supported(String? value) =>
      WidgetDestinationTap.parse(value) == null ? null : value;

  // Android reserves the first two arguments for the launch appearance.
  static String? fromEntrypointArgs(List<String> args) =>
      args.length > 2 ? _supported(args[2]) : null;

  /// The engine buffers the latest warm tap until the shell starts listening.
  Stream<WidgetDestinationTap> warmDestinations() {
    final taps = StreamController<WidgetDestinationTap>();
    taps.onListen = () {
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'openDestination') throw MissingPluginException();
        final argument = call.arguments;
        final tap = argument is String
            ? WidgetDestinationTap.parse(argument)
            : null;
        if (tap != null) taps.add(tap);
      });
    };
    taps.onCancel = () => _channel.setMethodCallHandler(null);
    return taps.stream;
  }

  Future<String?> getInitialDestination() async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final destination = await _channel
          .invokeMethod<String>('initialDestination')
          .timeout(const Duration(seconds: 1));
      return _supported(destination);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      // A widget deep-link hint must never keep the main app behind its
      // startup gate. Open Today when Android does not answer promptly.
      return null;
    }
  }
}
