import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/presentation/screens/quick_guide.dart';

void main() {
  for (final mode in ScheduleMode.values) {
    testWidgets(
      'quick guide follows ${mode.name} and supports Back and completion',
      (tester) async {
        tester.view.physicalSize = mode == ScheduleMode.workOnly
            ? const Size(640, 320)
            : const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var closed = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: mode.index.isEven ? ThemeData.dark() : ThemeData.light(),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
              child: QuickGuide(mode: mode, onClose: () => closed++),
            ),
          ),
        );
        Future<void> advance(String label) async {
          final action = find.text(label);
          expect(action.hitTestable(), findsOneWidget);
          await tester.tap(action);
          await tester.pumpAndSettle();
        }

        final target = find.byKey(const ValueKey('try-guide-action'));
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(find.textContaining('Study session'), findsOneWidget);
        expect(closed, 0);
        await advance('Next');
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.text('Welcome to StudyShift'), findsOneWidget);
        for (final heading in [
          'Plan a day',
          if (mode == ScheduleMode.workOnly ||
              mode == ScheduleMode.workAndSchool)
            'Track your shifts',
          if (mode == ScheduleMode.schoolOnly ||
              mode == ScheduleMode.workAndSchool)
            'Keep up with classes',
          'Review before saving',
          'Make it yours',
        ]) {
          await advance('Next');
          expect(find.text(heading), findsOneWidget);
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
          expect(target, findsNothing);
          if (heading == 'Track your shifts') {
            for (final (label, state) in [
              ('Pause shift', 'Paused'),
              ('Resume shift', 'Working'),
              ('Finish shift', 'Shift finished'),
              ('Try again', 'Start shift'),
            ]) {
              await tester.ensureVisible(find.text(label));
              await tester.pumpAndSettle();
              await advance(label);
              expect(find.text(state), findsOneWidget);
            }
          }
          expect(closed, 0);
        }
        await advance('Get started');
        expect(closed, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
