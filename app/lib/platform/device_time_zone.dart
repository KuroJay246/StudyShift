import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'web_browser_adapter.dart';

abstract interface class DeviceTimeZone {
  Future<String> getLocalIanaId();
}

class AndroidDeviceTimeZone implements DeviceTimeZone {
  const AndroidDeviceTimeZone();

  static const _channel = MethodChannel('app.shiftstudy/time_zone');

  @override
  Future<String> getLocalIanaId() async {
    final id = await _channel.invokeMethod<String>('localIanaTimeZone');
    if (id == null || id.isEmpty) {
      throw StateError('Android did not return a time-zone ID.');
    }
    return id;
  }
}

/// Uses the browser's IANA time zone in the isolated Flutter Web preview.
class BrowserDeviceTimeZone implements DeviceTimeZone {
  const BrowserDeviceTimeZone();

  @override
  Future<String> getLocalIanaId() async {
    final id = WebBrowserAdapter.localIanaTimeZone;
    if (id.isEmpty) {
      throw StateError('The browser did not return a time-zone ID.');
    }
    return id;
  }
}

DeviceTimeZone localDeviceTimeZone() =>
    kIsWeb ? const BrowserDeviceTimeZone() : const AndroidDeviceTimeZone();
