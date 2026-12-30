import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/widgets/schedule_event_tile.dart';

void main() {
  final event = ScheduleItem(
    id: 'practice',
    kind: ScheduleKind.classSession,
    title: 'Studio practice',
    startDate: const CivilDate(2030, 1, 7),
    intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 600)],
  );

  Future<void> showEvent(
    WidgetTester tester, {
    required VoidCallback onTap,
    double scale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SingleChildScrollView(
              child: SizedBox(
                width: 288, // 320dp phone with 16dp margins.
                child: ScheduleEventTile(
                  item: event,
                  use24Hour: true,
                  conflict: true,
                  statusLabel: 'Next up',
                  onTap: onTap,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a card announces its details once and remains actionable', (
    tester,
  ) async {
    var taps = 0;
    await showEvent(tester, onTap: () => taps++);
    final semantics = tester.getSemantics(find.byType(InkWell));
    expect(semantics.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    for (final value in [
      event.title,
      'Next up',
      'Schedule conflict',
      '08:00',
    ]) {
      expect(value.allMatches(semantics.label), hasLength(1), reason: value);
    }
    await tester.tap(find.text(event.title));
    expect(taps, 1);
  });

  testWidgets('large text gives the title space and names the conflict', (
    tester,
  ) async {
    await showEvent(tester, scale: 2, onTap: () {});
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text(event.title)).width, greaterThan(230));
    expect(find.text('Schedule conflict'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Schedule conflict')).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text(event.title)).dy),
    );
  });
}
