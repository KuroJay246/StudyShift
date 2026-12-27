import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/presentation/screens/widget_appearance_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/widget');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('empty state explains how to add the first widget', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'activeInstances' => <Object?>[],
        _ => null,
      },
    );
    await tester.pumpWidget(const MaterialApp(home: WidgetAppearancePage()));
    await tester.pumpAndSettle();

    expect(find.text('Home-screen widgets'), findsOneWidget);
    expect(find.textContaining('No StudyShift widgets'), findsOneWidget);
    expect(find.text('Add a widget'), findsOneWidget);
  });

  testWidgets('opens native editor for selected active widget', (tester) async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'activeInstances' => <Object?>[
          <String, Object>{
            'id': 17,
            'provider': 'today',
            'type': 1,
            'content': 1,
            'appearance': 3,
            'opacity': 85,
          },
        ],
        'configureInstance' => true,
        _ => null,
      };
    });
    await tester.pumpWidget(const MaterialApp(home: WidgetAppearancePage()));
    await tester.pumpAndSettle();

    expect(find.text('Today’s schedule'), findsOneWidget);
    expect(find.text('Work · Glass · 85% opacity'), findsOneWidget);
    expect(find.text('Add a widget'), findsOneWidget);
    await tester.tap(find.text('Add a widget'));
    await tester.pumpAndSettle();
    expect(find.text('Next event'), findsOneWidget);
    expect(find.text('Today’s schedule'), findsNWidgets(2));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Today’s schedule'));
    await tester.pumpAndSettle();

    expect(
      calls.any(
        (call) =>
            call.method == 'configureInstance' &&
            (call.arguments as Map)['id'] == 17,
      ),
      isTrue,
    );
  });

  testWidgets(
    'distinct widget families and duplicate placements target the right editor',
    (tester) async {
      int? selected;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'configureInstance') {
          selected = (call.arguments as Map)['id'] as int;
          return true;
        }
        return [
          for (final id in [11, 27, 43, 54])
            {
              'id': id,
              'provider': id == 43 ? 'week' : 'schedule',
              'type': id == 54 ? 1 : 0,
              'content': 1,
              'appearance': 2,
              'opacity': 85,
            },
        ];
      });
      await tester.pumpWidget(const MaterialApp(home: WidgetAppearancePage()));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.schedule_outlined), findsNWidgets(2));
      expect(find.byIcon(Icons.date_range_outlined), findsOneWidget);
      expect(find.byIcon(Icons.today_outlined), findsOneWidget);
      await tester.tap(find.text('Next event · 2 of 2'));
      await tester.pumpAndSettle();
      expect(selected, 27);
    },
  );
}
