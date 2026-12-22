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
import 'package:shift_study/presentation/screens/schedule_pages.dart';

import 'package:shift_study/presentation/screens/schedule_import_page.dart';
import 'package:shift_study/presentation/screens/widget_appearance_page.dart';

class _TestTimeZone implements DeviceTimeZone {
  @override
  Future<String> getLocalIanaId() async => 'America/Barbados';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/widget');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(
    () => messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'activeInstances' ? <Object?>[] : null,
    ),
  );
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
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
        final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
        addTearDown(database.close);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              scheduleDatabaseProvider.overrideWithValue(database),
              scheduleItemsProvider.overrideWith((ref) => Stream.value([])),
              appPreferencesProvider.overrideWith(
                (ref) async => AppPreferences(scheduleMode: mode),
              ),
              deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
            ],
            child: MaterialApp(
              theme: mode.index.isEven ? AppTheme.dark() : AppTheme.light(),
              home: MediaQuery(
                data: MediaQueryData(
                  size: tester.view.physicalSize,
                  textScaler: TextScaler.linear(1.5),
                ),
                child: ScheduleShell(
                  mode: mode,
                  onFirstGuideClosed: () => closed++,
                ),
              ),
            ),
          ),
        );
        Future<void> advance(String label) async {
          final action = find.text(label);
          expect(action.hitTestable(), findsOneWidget);
          await tester.tap(action);
          await tester.pumpAndSettle();
        }

        Future<void> visit(Type page) async {
          final target = find.byKey(const ValueKey('guide-open'));
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          // Today can animate continuously. Wait for the navigation transition.
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump();
          expect(find.byType(page), findsOneWidget);
          expect(
            find.byKey(const ValueKey('guide-highlight')).hitTestable(),
            findsWidgets,
            reason: page.toString(),
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(target, findsOneWidget);
          expect(closed, 0);
        }

        await visit(TodayPage);
        await advance('Next');
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.text('Welcome to StudyShift'), findsOneWidget);
        for (final page in [
          WeekPage,
          if (mode == ScheduleMode.workOnly ||
              mode == ScheduleMode.workAndSchool)
            WorkPage,
          if (mode == ScheduleMode.schoolOnly ||
              mode == ScheduleMode.workAndSchool)
            StudyPage,
          ScheduleImportPage,
          WidgetAppearancePage,
        ]) {
          await advance('Next');
          await visit(page);
        }
        await advance('Get started');
        expect(closed, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
