/// Compile-time switches used only by the local browser development workflow.
/// They remain disabled for regular Android and future native iOS builds.
abstract final class WebPreviewEnvironment {
  static const enabled = bool.fromEnvironment('STUDYSHIFT_WEB_DEV');
  static const databaseName = String.fromEnvironment(
    'STUDYSHIFT_WEB_DATABASE_NAME',
    defaultValue: 'shift_study_web',
  );
  static const displayedVersion = String.fromEnvironment(
    'STUDYSHIFT_WEB_VERSION',
    defaultValue: '0.3.1 Web Preview',
  );
}
