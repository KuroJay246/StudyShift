import 'dart:ui' show SemanticsAction;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/platform/device_time_zone.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/event_editor_page.dart';

class _FixtureZone implements DeviceTimeZone {
  @override
  Future<String> getLocalIanaId() async => 'America/Barbados';
}

void main() {
  const editors = {
    'shift': EventEditorPage(kind: ScheduleKind.work),
    'call-out': EventEditorPage(
      kind: ScheduleKind.work,
      initialWorkCategory: WorkCategory.callOut,
    ),
    'class': EventEditorPage(kind: ScheduleKind.classSession),
    'assignment': EventEditorPage(
      kind: ScheduleKind.deadline,
      initialDeadlineType: DeadlineType.assignment,
    ),
    'exam': EventEditorPage(
      kind: ScheduleKind.deadline,
      initialDeadlineType: DeadlineType.examination,
    ),
    'personal': EventEditorPage(kind: ScheduleKind.personal),
  };
  for (final entry in editors.entries) {
    testWidgets(
      '${entry.key} retains edits across compact keyboard scrolling',
      (tester) async {
        const size = Size(360, 740);
        const keyboard = 290.0;
        await _pumpEditor(tester, entry.value, size);
        final title = find.byKey(const ValueKey('event-title-field'));
        await tester.enterText(title, 'Sample entry');
        tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        expect(
          tester.getBottomLeft(title).dy,
          lessThan(size.height - keyboard),
        );

        final list = find.byType(Scrollable).first;
        final details = find.text('Additional details');
        await tester.scrollUntilVisible(details, 180, scrollable: list);
        await tester.pumpAndSettle();
        await tester.tap(details);
        await tester.pumpAndSettle();
        final notes = find.byKey(const ValueKey('event-notes-field'));
        await tester.scrollUntilVisible(notes, 150, scrollable: list);
        await tester.pumpAndSettle();
        await tester.enterText(notes, 'Sample notes');
        await tester.pumpAndSettle();
        expect(notes.hitTestable(), findsOneWidget);
        expect(tester.getCenter(notes).dy, lessThan(size.height - keyboard));
        expect(find.text('Sample notes'), findsOneWidget);
        final save = find.byKey(const ValueKey('event-save-button'));
        expect(save.hitTestable(), findsOneWidget);
        expect(
          tester.getBottomLeft(save).dy,
          lessThanOrEqualTo(size.height - keyboard),
        );
        expect(
          tester.getCenter(notes).dy,
          lessThan(tester.getTopLeft(save).dy),
        );

        // A landscape keyboard can leave too little room for a bottom bar.
        if (entry.key == 'shift') {
          tester.view.physicalSize = const Size(740, 360);
          tester.view.viewInsets = const FakeViewPadding(bottom: 190);
          await tester.pumpAndSettle();
          expect(save.hitTestable(), findsOneWidget);
          expect(tester.getBottomLeft(save).dy, lessThanOrEqualTo(170));
          expect(tester.getSize(save).shortestSide, greaterThanOrEqualTo(48));
          expect(tester.getSize(list).height, greaterThanOrEqualTo(96));
          expect(find.text('Sample notes'), findsOneWidget);
          tester.view.physicalSize = size;
        }

        FocusManager.instance.primaryFocus?.unfocus();
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(title, -240, scrollable: list);
        await tester.pumpAndSettle();
        expect(find.text('Sample entry'), findsOneWidget);
        expect(save.hitTestable(), findsOneWidget);
        expect(tester.getSize(save).height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
        // Drain Drift's zero-delay subscription cleanup inside the fake clock.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('split intervals have distinct accessible removal targets', (
    tester,
  ) async {
    await _pumpEditor(tester, editors['shift']!, const Size(360, 740));
    final add = find.text('Add split interval');
    await tester.scrollUntilVisible(
      add,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    final remove = find.byIcon(Icons.remove_circle_outline);
    expect(remove, findsNWidgets(2));
    for (var i = 1; i <= 2; i++) {
      final target = find.ancestor(
        of: remove.at(i - 1),
        matching: find.byType(IconButton),
      );
      expect(tester.getSize(target).shortestSide, greaterThanOrEqualTo(48));
      expect(find.byTooltip('Remove interval $i'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('calendar colors remain readable and actionable at large text', (
    tester,
  ) async {
    await _pumpEditor(
      tester,
      editors['personal']!,
      const Size(320, 740),
      scale: 2,
    );
    final picker = find.byTooltip('Choose Personal color');
    await tester.scrollUntilVisible(
      picker,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(picker);
    await tester.pumpAndSettle();
    final color = find.bySemanticsLabel('Blue calendar color');
    expect(
      tester
          .getSemantics(color)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isTrue,
    );
    expect(
      tester.getSize(find.text('Blue')).height,
      lessThanOrEqualTo(
        tester
            .getSize(find.byKey(const ValueKey('calendar-color-blue')))
            .height,
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}

Future<void> _pumpEditor(
  WidgetTester tester,
  EventEditorPage page,
  Size size, {
  double scale = 1.5,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetViewInsets);

  final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
  final container = ProviderContainer(
    overrides: [
      scheduleDatabaseProvider.overrideWith((ref) {
        ref.onDispose(database.close);
        return database;
      }),
      deviceTimeZoneProvider.overrideWith((_) => _FixtureZone()),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: page,
      ),
    ),
  );
  await tester.pumpAndSettle();
}
