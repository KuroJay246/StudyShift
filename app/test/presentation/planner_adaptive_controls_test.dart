import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

Future<void> _open(
  WidgetTester tester,
  Widget page, {
  Stream<List<ScheduleItem>> Function()? events,
}) async {
  tester.view.physicalSize = const Size(320, 260);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        scheduleItemsProvider.overrideWith(
          (ref) => events?.call() ?? Stream.value([]),
        ),
        appPreferencesProvider.overrideWith(
          (ref) async =>
              AppPreferences(scheduleMode: ScheduleMode.workAndSchool),
        ),
        academicTermsProvider.overrideWith((ref) => Stream.value([])),
        workSessionsProvider.overrideWith((ref) => Stream.value([])),
        workOvertimeAdjustmentsProvider.overrideWith((ref) => Stream.value([])),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(body: page),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
  });

  testWidgets(
    'Short Study windows can scroll from term settings to the class action',
    (tester) async {
      await _open(tester, const StudyPage());
      expect(tester.takeException(), isNull);
      expect(find.text('Academic terms'), findsOneWidget);
      final add = find.text('Add class');
      await tester.scrollUntilVisible(
        add,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(add.hitTestable(), findsOneWidget);
      expect(find.text('Academic terms').hitTestable(), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Plans empty state keeps both lines readable at double text', (
    tester,
  ) async {
    await _open(tester, const PlansPage());
    for (final label in [
      'Make room for your plans',
      'Add appointments and the personal events you want to remember.',
    ]) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      expect(paragraph.didExceedMaxLines, isFalse, reason: label);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Local read failure keeps details private and supports retry at double text',
    (tester) async {
      var reads = 0;
      await _open(
        tester,
        const PlansPage(),
        events: () => ++reads == 1
            ? Stream.error(StateError('synthetic-db-detail'))
            : Stream.value([]),
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('synthetic-db-detail'), findsNothing);
      final retry = find.text('Try again');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(find.text('Make room for your plans'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
