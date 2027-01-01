import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/platform/device_time_zone.dart';
import 'package:shift_study/platform/local_reminders.dart';
import 'package:shift_study/presentation/app.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/widgets/study_shift_navigation_bar.dart';

class _TestTimeZone implements DeviceTimeZone {
  @override
  Future<String> getLocalIanaId() async => 'America/Barbados';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestWidgetsFlutterBinding
        .instance
        .platformDispatcher
        .accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
  });
  tearDown(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher
        .clearAccessibilityFeaturesTestValue();
  });

  testWidgets(
    'warm widget taps preserve a draft and open only the latest valid tab',
    (tester) async {
      await _showApp(tester, const Stream.empty(), [_event()]);
      final context = tester.element(find.byType(ScheduleShell));
      unawaited(
        Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => const Scaffold(body: TextField())),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Unsaved draft');
      await _tapWidget(tester, 'week');
      await _tapWidget(tester, 'work');
      await _tapWidget(tester, 'settings');
      await tester.pumpAndSettle();
      expect(find.text('Unsaved draft'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Add work entry'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(StudyShiftNavigationBar),
          matching: find.text('Today'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Add work entry'), findsNothing);
      await _tapWidget(tester, 'work');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Add work entry'), findsOneWidget);
      await _tapWidget(tester, 'week');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Add event'), findsOneWidget);
    },
  );

  testWidgets(
    'reminder waits for an open dialog and repeated taps do not stack',
    (tester) async {
      final taps = StreamController<ReminderDestination>();
      addTearDown(taps.close);
      await _showApp(tester, taps.stream, [_event()]);
      final context = tester.element(find.byType(ScheduleShell));
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(title: Text('Review first')),
        ),
      );
      await tester.pumpAndSettle();
      taps.add(_destination());
      await tester.pumpAndSettle();
      expect(find.text('Class detail'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Class detail'), findsOneWidget);
      taps.add(_destination());
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Class detail'), findsNothing);
    },
  );

  testWidgets('a running app opens event details when its reminder is tapped', (
    tester,
  ) async {
    final taps = StreamController<ReminderDestination>();
    addTearDown(taps.close);
    await _showApp(tester, taps.stream, [_event()]);

    taps.add(_destination());
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text('Class detail'), findsOneWidget);
    expect(find.text('Reminder event'), findsOneWidget);
  });

  testWidgets('the same reminder can reopen details after the page closes', (
    tester,
  ) async {
    final taps = StreamController<ReminderDestination>();
    addTearDown(taps.close);
    await _showApp(tester, taps.stream, [_event()]);

    taps.add(_destination());
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Class detail'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Class detail'), findsNothing);

    taps.add(_destination());
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Class detail'), findsOneWidget);
  });

  testWidgets('a cold-start reminder opens its event after schedule load', (
    tester,
  ) async {
    await _showApp(tester, Stream.value(_destination()), [_event()]);
    await tester.pumpAndSettle();

    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text('Class detail'), findsOneWidget);
    expect(find.text('Reminder event'), findsOneWidget);
  });

  testWidgets('a reminder for a deleted event explains why it cannot open', (
    tester,
  ) async {
    await _showApp(tester, Stream.value(_destination()), const []);
    await tester.pumpAndSettle();

    expect(find.text('Reminder event'), findsNothing);
    expect(find.text('This event is no longer available.'), findsOneWidget);
  });
}

Future<void> _tapWidget(WidgetTester tester, String destination) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'app.shiftstudy/widget',
    const StandardMethodCodec().encodeMethodCall(
      MethodCall('openDestination', destination),
    ),
    (_) {},
  );
}

Future<void> _showApp(
  WidgetTester tester,
  Stream<ReminderDestination> taps,
  List<ScheduleItem> items,
) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
  final container = ProviderContainer(
    overrides: [
      scheduleDatabaseProvider.overrideWith((ref) {
        ref.onDispose(database.close);
        return database;
      }),
      deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      scheduleItemsProvider.overrideWith((ref) => Stream.value(items)),
      reminderDestinationsProvider.overrideWith((ref) => taps),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const ScheduleShell(mode: ScheduleMode.workAndSchool),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

ReminderDestination _destination() => ReminderDestination(
  itemId: 'reminder-event',
  occurrenceDate: CivilDate(2026, 11, 16),
);

ScheduleItem _event() => ScheduleItem(
  id: 'reminder-event',
  kind: ScheduleKind.classSession,
  title: 'Reminder event',
  startDate: const CivilDate(2026, 11, 16),
  intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
  timeZoneId: 'America/Barbados',
  reminderMinutesBefore: 15,
);
