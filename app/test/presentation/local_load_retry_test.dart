import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_import_history_repository.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_import_history_page.dart';
import 'package:shift_study/presentation/screens/work_directory_settings_page.dart';

void main() {
  for (final (page, message, recovered) in [
    (
      const ScheduleImportHistoryPage(),
      'Import history is unavailable.',
      'No accepted imports yet',
    ),
    (
      const WorkDirectorySettingsPage(),
      'Work directory settings could not be loaded.',
      'Choose the work details you use.',
    ),
  ]) {
    testWidgets('${page.runtimeType} retries a failed local read', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 208));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var reads = 0;
      final failure = StateError('synthetic-local-path');
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            if (page is ScheduleImportHistoryPage)
              scheduleImportHistoryProvider.overrideWith(
                (_) => ++reads == 1
                    ? Stream.error(failure)
                    : Stream.value(const <ScheduleImportHistoryEntry>[]),
              )
            else
              appPreferencesProvider.overrideWith((_) async {
                if (++reads == 1) throw failure;
                return const AppPreferences();
              }),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2),
                padding: const EdgeInsets.only(bottom: 24),
              ),
              child: child!,
            ),
            home: page,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(find.textContaining('synthetic-local-path'), findsNothing);
      final retry = find.widgetWithText(FilledButton, 'Try again');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      expect(retry.hitTestable(), findsOneWidget);
      expect(tester.getRect(retry).bottom, lessThanOrEqualTo(208 - 24));
      expect(tester.getSize(retry).height, greaterThanOrEqualTo(48));
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(find.text(message), findsNothing);
      await tester.scrollUntilVisible(find.text(recovered), 100);
      expect(find.text(recovered), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
