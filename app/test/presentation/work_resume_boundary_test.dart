import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

void main() {
  testWidgets('Work realigns midnight after prolonged sleep', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    var now = DateTime(2026, 11, 30, 21, 15);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWith((ref) => database)],
        child: MaterialApp(
          home: Scaffold(body: WorkPage(clock: () => now)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('November 2026'), findsOneWidget);

    // No timer ticks while suspended. Resume one second before midnight.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = DateTime(2026, 12, 31, 23, 59, 59);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('December 2026'), findsOneWidget);

    // The pre-sleep timer would still be almost a minute away.
    now = DateTime(2027, 1, 1);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('January 2027'), findsOneWidget);
    expect(find.text('December 2026'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    // Allow Drift to release cancelled query streams on the next event turn.
    await tester.pump(const Duration(milliseconds: 1));
    expect(tester.takeException(), isNull);
  });
}
