import 'package:flutter/services.dart';

/// Clears StudyShift-owned Android presentation and prompt-history state.
/// OS-owned permissions, launcher widget placements, and external app records
/// are intentionally outside this bridge.
class AppOwnedStateResetBridge {
  const AppOwnedStateResetBridge();

  static const _channel = MethodChannel('app.shiftstudy/app_state_reset');

  Future<bool> clear() async =>
      await _channel.invokeMethod<bool>('clearAppOwnedState') ?? false;
}
