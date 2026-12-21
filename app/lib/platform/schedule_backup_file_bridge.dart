import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'web_browser_adapter.dart';

class ScheduleBackupFileBridge {
  const ScheduleBackupFileBridge();

  static const _channel = MethodChannel('app.shiftstudy/backup');

  Future<bool> save(Uint8List bytes, {required String fileName}) async {
    if (kIsWeb) {
      await WebBrowserAdapter.downloadBytes(
        bytes,
        fileName: fileName,
        mimeType: 'application/octet-stream',
      );
      return true;
    }
    final saved = await _channel.invokeMethod<bool>('saveBackup', {
      'bytes': bytes,
      'fileName': fileName,
    });
    if (saved == null) {
      throw PlatformException(
        code: 'backup_save_result_missing',
        message: 'Android did not confirm whether the backup was saved.',
      );
    }
    return saved;
  }

  Future<String?> consumePendingSaveOutcome() async {
    if (kIsWeb) return null;
    return _channel.invokeMethod<String>('consumeBackupSaveOutcome');
  }

  Future<Uint8List?> open() async {
    if (kIsWeb) {
      final selected = await WebBrowserAdapter.pickFile(
        accept: '.ssbackup,application/octet-stream',
      );
      return selected?.bytes;
    }
    return _channel.invokeMethod<Uint8List?>('openBackup');
  }
}
