import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Taps are events. Two taps on the same widget must each reach the shell
/// even if Riverpod has already seen that destination name.
class WidgetDestinationTap {
  const WidgetDestinationTap(this.destination);
  final String destination;
}

/// Reads the destination passed by a native Android schedule widget tap.
class WidgetLaunchDestinationBridge {
  const WidgetLaunchDestinationBridge();

  static const MethodChannel _channel = MethodChannel('app.shiftstudy/widget');

  static String? _supported(String? value) => switch (value) {
    'today' || 'week' || 'work' || 'study' => value,
    _ => null,
  };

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
        final destination = argument is String ? _supported(argument) : null;
        if (destination != null) taps.add(WidgetDestinationTap(destination));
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
