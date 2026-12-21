import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'web_browser_adapter.dart';

class ScheduleExportFileBridge {
  const ScheduleExportFileBridge();

  static const _channel = MethodChannel('app.shiftstudy/export');

  Future<bool> save(Uint8List bytes, {required String fileName}) async {
    if (kIsWeb) {
      await WebBrowserAdapter.downloadBytes(
        bytes,
        fileName: fileName,
        mimeType: 'text/calendar;charset=utf-8',
      );
      return true;
    }
    return await _channel.invokeMethod<bool>('saveCalendar', {
          'bytes': bytes,
          'fileName': fileName,
        }) ??
        false;
  }
}
