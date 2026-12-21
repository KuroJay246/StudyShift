// Browser-only APIs are isolated behind web_browser_adapter.dart so native
// Android and future iOS builds never import dart:html.
// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

class BrowserSelectedFile {
  const BrowserSelectedFile({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

class WebBrowserAdapter {
  static const _retainedFilePrefix = 'studyshift-web-preview-file:';
  static const _retainedFileKeyPrefix = 'studyshift.web.preview.file.';
  static const _maximumRetainedFileBytes = 1024 * 1024;

  static Future<BrowserSelectedFile?> pickFile({required String accept}) async {
    final input = html.FileUploadInputElement()
      ..accept = accept
      ..multiple = false
      ..style.display = 'none';
    html.document.body?.append(input);
    final completer = Completer<BrowserSelectedFile?>();
    final changeSubscription = input.onChange.listen((_) async {
      if (completer.isCompleted) return;
      final files = input.files;
      final file = files == null || files.isEmpty ? null : files.first;
      if (file == null) {
        completer.complete(null);
        return;
      }
      final reader = html.FileReader();
      reader.onLoad.listen((_) {
        if (completer.isCompleted) return;
        final result = reader.result;
        if (result is! ByteBuffer) {
          completer.completeError(
            const FormatException('The selected file could not be read.'),
          );
          return;
        }
        completer.complete(
          BrowserSelectedFile(name: file.name, bytes: Uint8List.view(result)),
        );
      });
      reader.onError.listen((_) {
        if (!completer.isCompleted) {
          completer.completeError(
            const FormatException('The selected file could not be read.'),
          );
        }
      });
      reader.readAsArrayBuffer(file);
    });
    input.addEventListener('cancel', (_) {
      if (!completer.isCompleted) completer.complete(null);
    });
    try {
      input.click();
      return await completer.future.timeout(const Duration(minutes: 3));
    } on TimeoutException {
      return null;
    } finally {
      await changeSubscription.cancel();
      input.remove();
    }
  }

  static Future<void> downloadBytes(
    Uint8List bytes, {
    required String fileName,
    required String mimeType,
  }) async {
    if (bytes.isEmpty) throw const FormatException('The file is empty.');
    final blob = html.Blob([bytes], mimeType);
    final objectUrl = html.Url.createObjectUrlFromBlob(blob);
    final anchor = html.AnchorElement(href: objectUrl)
      ..download = _safeFileName(fileName)
      ..style.display = 'none';
    html.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
    Timer(
      const Duration(seconds: 2),
      () => html.Url.revokeObjectUrl(objectUrl),
    );
  }

  static String? readLocalValue(String key) {
    try {
      return html.window.localStorage[key];
    } on Object {
      return null;
    }
  }

  static bool writeLocalValue(String key, String value) {
    try {
      html.window.localStorage[key] = value;
      return true;
    } on Object {
      return false;
    }
  }

  static bool removeLocalValue(String key) {
    try {
      html.window.localStorage.remove(key);
      return true;
    } on Object {
      return false;
    }
  }

  static String? retainImportFile({
    required String name,
    required Uint8List bytes,
  }) {
    if (bytes.isEmpty || bytes.length > _maximumRetainedFileBytes) return null;
    final id =
        '${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 32)}';
    final value = jsonEncode({'name': name, 'bytes': base64Encode(bytes)});
    if (!writeLocalValue('$_retainedFileKeyPrefix$id', value)) return null;
    return '$_retainedFilePrefix$id';
  }

  static BrowserSelectedFile? readRetainedImportFile(String uri) {
    if (!uri.startsWith(_retainedFilePrefix)) return null;
    final id = uri.substring(_retainedFilePrefix.length);
    final encoded = readLocalValue('$_retainedFileKeyPrefix$id');
    if (encoded == null) return null;
    try {
      final value = jsonDecode(encoded);
      if (value is! Map ||
          value['name'] is! String ||
          value['bytes'] is! String) {
        return null;
      }
      return BrowserSelectedFile(
        name: value['name'] as String,
        bytes: Uint8List.fromList(base64Decode(value['bytes'] as String)),
      );
    } on Object {
      return null;
    }
  }

  static bool removeRetainedImportFile(String uri) {
    if (!uri.startsWith(_retainedFilePrefix)) return false;
    final id = uri.substring(_retainedFilePrefix.length);
    return removeLocalValue('$_retainedFileKeyPrefix$id');
  }

  static String get localIanaTimeZone {
    try {
      final intl = globalContext['Intl'] as JSObject?;
      final constructor = intl?['DateTimeFormat'] as JSFunction?;
      if (constructor == null) return 'UTC';
      final formatter = constructor.callAsConstructor<JSObject>();
      final options = formatter.callMethod<JSObject>('resolvedOptions'.toJS);
      final zone = options['timeZone'] as JSString?;
      final id = zone?.toDart;
      return id != null && id.isNotEmpty ? id : 'UTC';
    } on Object {
      return 'UTC';
    }
  }

  static String get origin => html.window.location.origin;

  static double get viewportWidth => html.window.innerWidth?.toDouble() ?? 0;

  static double get viewportHeight => html.window.innerHeight?.toDouble() ?? 0;

  static bool get isSecureContext => html.window.isSecureContext ?? false;

  static bool get prefersDarkAppearance =>
      html.window.matchMedia('(prefers-color-scheme: dark)').matches;

  static String _safeFileName(String value) {
    final cleaned = value
        .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '_')
        .trim();
    return cleaned.isEmpty ? 'studyshift-export' : cleaned;
  }
}
