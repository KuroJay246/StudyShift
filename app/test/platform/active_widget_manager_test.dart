import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/widget_configuration_profile.dart';
import 'package:shift_study/platform/active_widget_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/widget');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('private Plans widget survives profile and native instance decoding', () {
    const profile = WidgetConfigurationProfile(
      provider: 'today', type: 1, content: 5, appearance: 4,
      background: 0, opacity: 100, privacy: true,
    );
    expect(WidgetConfigurationProfile.tryParse(profile.toJson()), profile);
    final legacy = profile.toJson()..remove('privacy');
    expect(WidgetConfigurationProfile.tryParse(legacy)?.privacy, isFalse);
    expect(WidgetConfigurationProfile.tryParse({...legacy, 'privacy': 1}), isNull);
    final instance = ActiveWidgetInstance.tryParse({'id': 3, ...profile.toJson()});
    expect(instance?.subtitle, 'Plans · Transparent · Private');
  });

  test('lists the native Expanded Today widget instance', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'activeInstances') {
        return <Object?>[
          <String, Object>{
            'id': 23,
            'provider': 'today_expanded',
            'type': 5,
            'content': 0,
            'appearance': 0,
            'opacity': 100,
          },
        ];
      }
      return null;
    });

    final widgets = await const ActiveWidgetManager().activeInstances();

    expect(widgets, hasLength(1));
    expect(widgets.single.provider, 'today_expanded');
    expect(widgets.single.type, 5);
    expect(widgets.single.title, 'Today’s schedule · expanded');
  });

  test('transparent widget summary omits the disabled opacity setting', () {
    const widget = ActiveWidgetInstance(
      id: 42,
      provider: 'today',
      type: 1,
      content: 0,
      appearance: 4,
      opacity: 100,
    );

    expect(widget.subtitle, 'All schedules · Transparent');
  });

  test('translucent widget summary retains its active opacity setting', () {
    const widget = ActiveWidgetInstance(
      id: 43,
      provider: 'today',
      type: 1,
      content: 0,
      appearance: 3,
      opacity: 72,
    );

    expect(widget.subtitle, 'All schedules · Glass · 72% opacity');
  });
}
