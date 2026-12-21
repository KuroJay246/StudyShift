import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/secure_screen_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/security');

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    SecureScreenBridge.resetForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('sends the secure-screen choice to Android', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    bool? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'setSecureScreen');
          received = call.arguments as bool;
          return true;
        });

    expect(await const SecureScreenBridge().setEnabled(true), isTrue);
    expect(received, isTrue);
  });

  test('does not claim support outside Android', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var called = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          called = true;
          return true;
        });

    expect(SecureScreenBridge.isSupported, isFalse);
    expect(await const SecureScreenBridge().setEnabled(true), isFalse);
    expect(called, isFalse);
  });
}
