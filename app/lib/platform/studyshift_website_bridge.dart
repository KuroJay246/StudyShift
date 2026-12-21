import 'package:flutter/services.dart';

/// Opens only the official StudyShift distribution page or its release notes.
class StudyShiftWebsiteBridge {
  StudyShiftWebsiteBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('app.shiftstudy/website');

  static final websiteUri = Uri.parse(
    'https://kurojay246.github.io/StudyShift/',
  );
  static final releaseNotesUri = Uri.parse(
    'https://kurojay246.github.io/StudyShift/#release-notes',
  );

  final MethodChannel _channel;

  Future<bool> open(Uri uri) async {
    if (!_isAllowed(uri)) return false;
    try {
      return await _channel.invokeMethod<bool>('openStudyShiftUrl', {
            'url': uri.toString(),
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static bool _isAllowed(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host == 'kurojay246.github.io' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      uri.path == '/StudyShift/' &&
      uri.query.isEmpty &&
      (uri.fragment.isEmpty || uri.fragment == 'release-notes');
}
