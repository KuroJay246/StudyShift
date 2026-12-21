import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/studyshift_website_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/website');
  final calls = <MethodCall>[];
  final bridge = StudyShiftWebsiteBridge(channel: channel);

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return true;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('opens only the verified StudyShift site and release notes', () async {
    expect(await bridge.open(StudyShiftWebsiteBridge.websiteUri), isTrue);
    expect(await bridge.open(StudyShiftWebsiteBridge.releaseNotesUri), isTrue);
    expect(calls, hasLength(2));
    expect(calls.map((call) => call.method), everyElement('openStudyShiftUrl'));
  });

  test('does not send arbitrary or modified URLs to Android', () async {
    for (final uri in [
      Uri.parse('http://kurojay246.github.io/StudyShift/'),
      Uri.parse('https://kurojay246.github.io.evil.test/StudyShift/'),
      Uri.parse('https://user@kurojay246.github.io/StudyShift/'),
      Uri.parse('https://kurojay246.github.io/other/'),
      Uri.parse('https://kurojay246.github.io/StudyShift/?redirect=example'),
      Uri.parse('https://kurojay246.github.io/StudyShift/#private'),
    ]) {
      expect(await bridge.open(uri), isFalse);
    }
    expect(calls, isEmpty);
  });

  test(
    'returns false when Android cannot handle the website request',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            throw PlatformException(code: 'browser_unavailable');
          });
      expect(await bridge.open(StudyShiftWebsiteBridge.websiteUri), isFalse);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      expect(await bridge.open(StudyShiftWebsiteBridge.websiteUri), isFalse);
    },
  );
}
