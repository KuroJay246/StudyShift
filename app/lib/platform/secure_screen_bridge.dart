import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Applies Android's FLAG_SECURE to prevent screenshots and task previews.
/// The app database remains the source of truth; Android mirrors the value so
/// the flag can be restored before the first Flutter frame on later launches.
class SecureScreenBridge {
  const SecureScreenBridge({MethodChannel? channel, this.supported})
    : _channel = channel ?? const MethodChannel('app.shiftstudy/security');

  final MethodChannel _channel;
  final bool? supported;

  static bool? _lastApplied;

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get isAvailable => supported ?? isSupported;

  Future<bool> setEnabled(bool enabled) async {
    if (!isAvailable) return false;
    try {
      final applied = await _channel.invokeMethod<bool>(
        'setSecureScreen',
        enabled,
      );
      if (applied == true) _lastApplied = enabled;
      return applied == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<void> sync(bool enabled) async {
    if (!isSupported || _lastApplied == enabled) return;
    await const SecureScreenBridge().setEnabled(enabled);
  }

  @visibleForTesting
  static void resetForTesting() => _lastApplied = null;
}
