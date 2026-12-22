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
                    .copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!,
              ),
              home: entry.value,
            ),
          ),
        );
        await tester.pumpAndSettle();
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

        FocusManager.instance.primaryFocus?.unfocus();
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(title, -240, scrollable: list);
        await tester.pumpAndSettle();
        expect(find.text('Sample entry'), findsOneWidget);
        final save = find.byKey(const ValueKey('event-save-button'));
        expect(save.hitTestable(), findsOneWidget);
        expect(tester.getSize(save).height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
        // Drain Drift's zero-delay subscription cleanup inside the fake clock.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
}
