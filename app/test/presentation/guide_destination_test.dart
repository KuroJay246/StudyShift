import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/platform/device_time_zone.dart';
import 'package:shift_study/presentation/app.dart';
import 'package:shift_study/presentation/app_theme.dart';

class _Zone implements DeviceTimeZone {
  @override
  Future<String> getLocalIanaId() async => 'America/Barbados';
}

void main() {
  testWidgets('light guide outlines the correct control and clears on exit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const channel = MethodChannel('app.shiftstudy/widget');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'activeInstances' ? <Object?>[] : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    const mode = ScheduleMode.workAndSchool;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(db),
          scheduleItemsProvider.overrideWith((ref) => Stream.value([])),
          appPreferencesProvider.overrideWith(
            (ref) async => AppPreferences(scheduleMode: mode),
          ),
          deviceTimeZoneProvider.overrideWith((ref) => _Zone()),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: ScheduleShell(mode: mode, onFirstGuideClosed: () {}),
        ),
      ),
    );
    const cues = [
      ('Your schedule for the selected day', null),
      ('Open the entry form', 'Add event'),
      ('Open the entry form', 'Add work entry'),
      ('Open the entry form', 'Add a class, assignment, or exam'),
      ('Choose a roster or timetable to review', null),
      ('Choose a widget layout', null),
    ];
    final outline = find.byKey(const ValueKey('guide-highlight'));
    final open = find.byKey(const ValueKey('guide-open'));
    for (final (index, cue) in cues.indexed) {
      await tester.ensureVisible(open);
      await tester.pumpAndSettle();
      await tester.tap(open);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      final visible = outline.hitTestable();
      expect(visible, findsOneWidget, reason: 'Step ${index + 1}');
      final box = tester.widget<DecoratedBox>(visible);
      final colors = Theme.of(tester.element(visible)).colorScheme;
      expect(colors.brightness, Brightness.light);
      final border = (box.decoration as BoxDecoration).border! as Border;
      expect(border.top.color, colors.primary);
      expect(border.top.width, greaterThanOrEqualTo(2));
      expect(
        find.ancestor(
          of: visible,
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.hint == cue.$1,
          ),
        ),
        findsOneWidget,
      );
      if (cue.$2 case final String tooltip) {
        expect(
          find.descendant(of: visible, matching: find.byTooltip(tooltip)),
          findsOneWidget,
        );
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(outline, findsNothing);
      expect(find.text('${index + 1} of 6'), findsOneWidget);
      await tester.tap(find.text(index == 5 ? 'Get started' : 'Next'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(open, findsNothing);
    expect(outline, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
