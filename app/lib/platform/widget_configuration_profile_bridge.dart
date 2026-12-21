import 'package:flutter/services.dart';

import '../domain/widget_configuration_profile.dart';

/// Moves reusable widget setups to and from the encrypted backup payload.
/// Launcher-assigned widget IDs never cross this bridge.
class WidgetConfigurationProfileBridge {
  const WidgetConfigurationProfileBridge();

  static const _channel = MethodChannel('app.shiftstudy/widget_profiles');

  List<WidgetConfigurationProfile> _decodeProfiles(List<Object?>? values) {
    final rawProfiles = values ?? const <Object?>[];
    final profiles = <WidgetConfigurationProfile>[];
    for (var index = 0; index < rawProfiles.length; index++) {
      final profile = WidgetConfigurationProfile.tryParse(rawProfiles[index]);
      if (profile == null) {
        throw FormatException(
          'A saved widget setup could not be read (entry ${index + 1}).',
        );
      }
      profiles.add(profile);
    }
    return profiles;
  }

  Future<List<WidgetConfigurationProfile>> exportProfiles() async {
    try {
      final profiles = await _channel.invokeListMethod<Object?>(
        'exportProfiles',
      );
      return _decodeProfiles(profiles);
    } on MissingPluginException {
      return const [];
    }
  }

  Future<List<WidgetConfigurationProfile>> savedProfiles() async {
    try {
      final profiles = await _channel.invokeListMethod<Object?>(
        'savedProfiles',
      );
      return _decodeProfiles(profiles);
    } on MissingPluginException {
      return const [];
    }
  }

  Future<bool> restoreProfiles(
    List<WidgetConfigurationProfile> profiles, {
    required bool replace,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('restoreProfiles', {
            'profiles': profiles.map((profile) => profile.toJson()).toList(),
            'replace': replace,
          }) ??
          false;
    } on MissingPluginException {
      return profiles.isEmpty;
    }
  }
}

enum WidgetConfigurationRestoreStage { widgetProfiles, scheduleData }

/// Describes which side of a cross-store restore failed and whether the old
/// native widget setup profiles were recovered.
class WidgetConfigurationRestoreFailure implements Exception {
  const WidgetConfigurationRestoreFailure({
    required this.stage,
    required this.previousProfilesRestored,
    this.scheduleDataRolledBack = false,
  });

  final WidgetConfigurationRestoreStage stage;
  final bool previousProfilesRestored;

  /// True when the database restore callback failed inside its transaction.
  /// The callback must be a transactional database operation.
  final bool scheduleDataRolledBack;

  String get message => switch (stage) {
    WidgetConfigurationRestoreStage.widgetProfiles =>
      previousProfilesRestored
          ? 'Widget setups could not be restored. Your saved schedule was not changed, and your previous widget setups were restored.'
          : 'Widget setup restore failed. Your saved schedule was not changed, but your previous widget setups could not be restored.',
    WidgetConfigurationRestoreStage.scheduleData =>
      previousProfilesRestored
          ? 'Schedule restore failed. The SQLite transaction rolled back, and your previous widget setups were restored.'
          : 'Schedule restore failed. The SQLite transaction rolled back, but your previous widget setups could not be restored.',
  };

  @override
  String toString() => message;
}

/// Coordinates the native preference write with the SQLite restore.
///
/// SQLite remains the authoritative transactional store for schedule data.
/// Native widget profiles are written first and restored to their previous
/// state if either the native write or database transaction fails.
class WidgetConfigurationProfileRestoreCoordinator {
  const WidgetConfigurationProfileRestoreCoordinator();

  Future<T> restore<T>({
    required List<WidgetConfigurationProfile> previousProfiles,
    required List<WidgetConfigurationProfile> incomingProfiles,
    required bool replace,
    required Future<bool> Function(
      List<WidgetConfigurationProfile> profiles, {
      required bool replace,
    }) writeProfiles,
    required Future<T> Function() restoreScheduleData,
  }) async {
    var profilesWritten = false;
    try {
      profilesWritten = await writeProfiles(
        incomingProfiles,
        replace: replace,
      );
    } on Object {
      profilesWritten = false;
    }

    if (!profilesWritten) {
      final restored = await _restorePreviousProfiles(
        writeProfiles,
        previousProfiles,
      );
      throw WidgetConfigurationRestoreFailure(
        stage: WidgetConfigurationRestoreStage.widgetProfiles,
        previousProfilesRestored: restored,
      );
    }

    try {
      return await restoreScheduleData();
    } on Object {
      final restored = await _restorePreviousProfiles(
        writeProfiles,
        previousProfiles,
      );
      throw WidgetConfigurationRestoreFailure(
        stage: WidgetConfigurationRestoreStage.scheduleData,
        previousProfilesRestored: restored,
        scheduleDataRolledBack: true,
      );
    }
  }

  Future<bool> _restorePreviousProfiles(
    Future<bool> Function(
      List<WidgetConfigurationProfile> profiles, {
      required bool replace,
    }) writeProfiles,
    List<WidgetConfigurationProfile> previousProfiles,
  ) async {
    try {
      return await writeProfiles(previousProfiles, replace: true);
    } on Object {
      return false;
    }
  }
}
