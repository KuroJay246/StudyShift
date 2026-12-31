import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

bool supportsAndroidNotificationControls({
  required bool isWeb,
  required TargetPlatform platform,
}) => !isWeb && platform == TargetPlatform.android;

/// Read-only Android status. Device checks stay on the diagnostics screen.
class AndroidNotificationDiagnostics {
  const AndroidNotificationDiagnostics({
    required this.notificationsEnabled,
    required this.reminderChannelExists,
    required this.reminderChannelEnabled,
    required this.exactAlarmsAllowed,
    this.backgroundRestricted,
    this.powerSaveMode,
    this.locationEnabled,
    this.approximateLocationAllowed,
  });

  final bool? notificationsEnabled;
  final bool? reminderChannelExists;
  final bool? reminderChannelEnabled;
  final bool? exactAlarmsAllowed;
  final bool? backgroundRestricted;
  final bool? powerSaveMode;
  final bool? locationEnabled;
  final bool? approximateLocationAllowed;

  static AndroidNotificationDiagnostics fromPlatformValue(Object? value) {
    if (value is! Map) {
      throw const FormatException('Notification status is unavailable.');
    }
    // Explicit null means Android could not answer this particular check.
    for (final key in const [
      'notificationsEnabled',
      'reminderChannelExists',
      'exactAlarmsAllowed',
    ]) {
      if (!value.containsKey(key) || value[key] is! bool?) {
        throw const FormatException('Notification status is invalid.');
      }
    }
    final channelEnabled = value['reminderChannelEnabled'];
    if (channelEnabled != null && channelEnabled is! bool) {
      throw const FormatException('Notification status is invalid.');
    }
    final channelExists = value['reminderChannelExists'] as bool?;
    if ((channelExists == true) != (channelEnabled is bool)) {
      throw const FormatException('Notification status is incomplete.');
    }
    bool? optionalStatus(String key) {
      final status = value[key];
      return status is bool ? status : null;
    }

    return AndroidNotificationDiagnostics(
      notificationsEnabled: value['notificationsEnabled'] as bool?,
      reminderChannelExists: channelExists,
      reminderChannelEnabled: channelEnabled as bool?,
      exactAlarmsAllowed: value['exactAlarmsAllowed'] as bool?,
      backgroundRestricted: optionalStatus('backgroundRestricted'),
      powerSaveMode: optionalStatus('powerSaveMode'),
      locationEnabled: optionalStatus('locationEnabled'),
      approximateLocationAllowed: optionalStatus('approximateLocationAllowed'),
    );
  }
}

/// Opens the app's notification controls without changing their permission.
class NotificationSettingsBridge {
  const NotificationSettingsBridge({
    MethodChannel? channel,
    this._isWeb,
    this._platform,
  }) : _channel = channel ?? const MethodChannel('app.shiftstudy/settings');

  final MethodChannel _channel;
  final bool? _isWeb;
  final TargetPlatform? _platform;

  bool get isSupported => supportsAndroidNotificationControls(
    isWeb: _isWeb ?? kIsWeb,
    platform: _platform ?? defaultTargetPlatform,
  );

  Future<AndroidNotificationDiagnostics> readNotificationDiagnostics() async {
    if (!isSupported) {
      throw UnsupportedError('Android notification controls are unavailable.');
    }
    try {
      return AndroidNotificationDiagnostics.fromPlatformValue(
        await _channel.invokeMethod<Object?>('notificationDiagnostics'),
      );
    } on MissingPluginException {
      throw UnsupportedError(
        'Android notification diagnostics are unavailable in this build.',
      );
    }
  }

  Future<bool> openNotificationSettings() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('openNotificationSettings') ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> openExactAlarmSettings() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('openExactAlarmSettings') ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> wasNotificationPermissionRequested() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'wasNotificationPermissionRequested',
          ) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> recordNotificationPermissionRequest() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('recordNotificationPermissionRequest');
    } on MissingPluginException {
      // The native request may still have succeeded. Do not fail the page
      // merely because this optional history channel is not registered.
    }
  }
}
