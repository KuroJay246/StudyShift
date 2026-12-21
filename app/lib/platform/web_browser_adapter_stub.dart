import 'dart:typed_data';

class BrowserSelectedFile {
  const BrowserSelectedFile({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

/// Non-web fallback. Native Android and future iOS use their existing bridges.
class WebBrowserAdapter {
  static Future<BrowserSelectedFile?> pickFile({
    required String accept,
  }) async => null;

  static Future<void> downloadBytes(
    Uint8List bytes, {
    required String fileName,
    required String mimeType,
  }) async {}

  static String? readLocalValue(String key) => null;

  static bool writeLocalValue(String key, String value) => false;

  static bool removeLocalValue(String key) => false;

  static String? retainImportFile({
    required String name,
    required Uint8List bytes,
  }) => null;

  static BrowserSelectedFile? readRetainedImportFile(String uri) => null;

  static bool removeRetainedImportFile(String uri) => false;

  static String get localIanaTimeZone => 'UTC';

  static String get origin => 'Native application';

  static double get viewportWidth => 0;

  static double get viewportHeight => 0;

  static bool get isSecureContext => true;

  static bool get prefersDarkAppearance => false;
}
