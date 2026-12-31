import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/work_code_legend_page.dart';

void main() {
  testWidgets('directory sections fit at 320dp and 2x without clipping', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final inter = FontLoader('Inter')
        ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
      await inter.load();
    });
    await tester.binding.setSurfaceSize(const Size(320, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);
    const code = 'PM2LONGSYNTHETICCODE';
    await container
        .read(workCodeLegendRepositoryProvider)
        .save(
          const WorkCodeLegend(
            id: 'long-code',
            code: code,
            assignmentDetails: 'Synthetic',
          ),
        );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const WorkCodeLegendPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final title = tester.renderObject<RenderParagraph>(
      find.text('Work directory'),
    );
    expect(title.didExceedMaxLines, isFalse);
    expect(
      tester.getTopLeft(find.text('Synthetic')).dy,
      greaterThan(tester.getBottomLeft(find.text(code)).dy),
    );
    for (final name in ['Supervisors', 'Coworkers', 'Codes']) {
      final label = find.text(name);
      final text = tester.renderObject<RenderParagraph>(label);
      expect(text.didExceedMaxLines, isFalse, reason: name);
      expect(label.hitTestable(), findsOneWidget);
      final button = find.ancestor(of: label, matching: find.byType(InkWell));
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
      await tester.tap(label);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('large-text code hints and split times stay readable at 360 dp', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(workCodeLegendRepositoryProvider).save(
      const WorkCodeLegend(
        id: 'synthetic-split',
        code: 'SP',
        timeWindows: [
          WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
          WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
        ],
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5),
            ),
            child: child!,
          ),
          home: const WorkCodeLegendPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final hint = find.text('Search by code prefix');
    expect(tester.renderObject<RenderParagraph>(hint).didExceedMaxLines, isFalse);
    final first = find.text('Morning block:');
    final second = find.text('Afternoon block:');
    final ranges = find.textContaining('– ');
    expect(ranges, findsNWidgets(2));
    expect(
      tester.getTopLeft(second).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(ranges.first).dy),
    );
    expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(second).dy));
    expect(tester.getRect(ranges.last).right, lessThan(360));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'compact large-text directory supports clearing PM search via semantics',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
        ],
      );
      addTearDown(container.dispose);
      final codes = container.read(workCodeLegendRepositoryProvider);
      for (final code in ['AM', 'PM', 'PM2-LONGSYNTHETICCODE']) {
        await codes.save(
          WorkCodeLegend(
            id: 'synthetic-accessible-$code',
            code: code,
            assignmentDetails: 'Synthetic $code',
          ),
        );
      }

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.5),
              ),
              child: child!,
            ),
            home: const WorkCodeLegendPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('work-code-search'));
      await tester.enterText(search, 'pM');
      await tester.pumpAndSettle();
      expect(find.text('2 results'), findsOneWidget);
      expect(find.text('AM'), findsNothing);

      final code = find.text('PM2-LONGSYNTHETICCODE');
      await tester.ensureVisible(code);
      await tester.pumpAndSettle();
      expect(tester.getRect(code).right, lessThan(360));
      expect(tester.takeException(), isNull);

      final clear = find.semantics.byPredicate(
        (node) => node.tooltip == 'Clear search' || node.label == 'Clear search',
      );
      expect(clear, findsOne);
      tester.semantics.tap(clear);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      expect(clear, findsNothing);
      expect(find.text('2 results'), findsNothing);
      expect(find.text('AM'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
