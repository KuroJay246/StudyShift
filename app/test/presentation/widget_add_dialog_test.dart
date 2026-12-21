import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/widget_pin_requester.dart';
import 'package:shift_study/presentation/widgets/widget_add_dialog.dart';

void main() {
  const channel = MethodChannel('app.shiftstudy/widget');

  testWidgets(
    'Add widget offers and routes the two primary schedule families',
    (tester) async {
      final requested = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'requestPin');
            requested.add((call.arguments as Map)['family'] as String);
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAddWidgetDialog(context),
                child: const Text('Open widget choices'),
              ),
            ),
          ),
        ),
      );

      Future<void> openChoices() async {
        await tester.tap(find.text('Open widget choices'));
        await tester.pumpAndSettle();
        expect(find.text('Next event'), findsOneWidget);
        expect(find.text('Today’s schedule'), findsOneWidget);
        expect(find.byType(RadioListTile<WidgetFamily>), findsNWidgets(2));
      }

      await openChoices();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(requested, ['nextEvent']);

      await openChoices();
      await tester.tap(find.text('Today’s schedule'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(requested, ['nextEvent', 'today']);
    },
  );
}
