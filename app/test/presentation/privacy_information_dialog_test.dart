import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/presentation/widgets/privacy_information_dialog.dart';

void main() {
  testWidgets('privacy explains weather and local reminder previews', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPrivacyInformationDialog(context),
              child: const Text('Privacy policy'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Privacy policy'));
    await tester.pumpAndSettle();

    for (final disclosure in [
      'schedules reminders on this device',
      'Notification previews',
      'Hide sensitive notification content',
      'Weather is optional',
      'Open-Meteo receives place searches and forecast coordinates',
      'Follow my location',
      'approximate location only while StudyShift is open',
      'Choose a fixed place to stop following',
      'Smart Import reads documents on your device',
      'Encrypted backups',
      'GitHub Pages',
      'Google Drive',
      'IP address',
    ]) {
      expect(find.textContaining(disclosure), findsOneWidget);
    }

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
