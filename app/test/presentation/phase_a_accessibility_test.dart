import 'dart:io';
import 'dart:ui' show SemanticsAction;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/android_update_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/android_release_manifest.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/screens/app_update_page.dart';
import 'package:shift_study/presentation/widgets/schedule_details_sheet.dart';

Future<void> _mount(
  WidgetTester tester,
  Size size,
  ScheduleDatabase db,
  Widget home,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: size.width > size.height ? ThemeData.dark() : ThemeData.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.75)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _action(
  WidgetTester tester,
  String label, {
  bool tap = true,
}) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  expect(
    tester
        .getSemantics(target)
        .getSemanticsData()
        .hasAction(SemanticsAction.tap),
    isTrue,
    reason: label,
  );
  if (tap) {
    await tester.tap(target);
    await tester.pumpAndSettle();
  }
}

void main() {
  for (final size in [const Size(360, 740), const Size(740, 360)]) {
    testWidgets(
      'Update choices and skip cancellation with large text at $size',
      (tester) async {
        final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final service = AndroidUpdateService(
          updateDirectory: Directory.systemTemp,
        );
        final release = AndroidReleaseManifest(
          applicationId: 'app.shiftstudy.mobile',
          version: '0.4.9',
          versionCode: 62222,
          signingCertificateSha256: 'a' * 64,
          minimumSdk: 26,
          architectures: const ['arm64-v8a'],
          apkUrl: Uri.https('example.invalid', '/synthetic.apk'),
          apkSha256: 'b' * 64,
          apkSizeBytes: 1000,
          releaseNotes: const ['Synthetic update.'],
        );
        await _mount(
          tester,
          size,
          db,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => AppUpdatePage(
                      automaticAnnouncement: true,
                      updateService: service,
                      initialResult: AndroidUpdateCheckResult(
                        AndroidUpdateStatus.updateAvailable,
                        release: release,
                      ),
                    ),
                  ),
                ),
                child: const Text('Show update'),
              ),
            ),
          ),
        );
        await _action(tester, 'Show update');
        await _action(tester, 'Download update', tap: false);
        await _action(tester, 'Skip this version');
        await _action(tester, 'Keep update');
        await _action(tester, 'Not now');
        expect(find.text('Show update'), findsOneWidget);
        expect(
          (await db.getPreferences())['app_update_skipped_version'],
          isNull,
        );
      },
    );
  }
  testWidgets(
    'Large text active shift exposes pause and resume but no destructive undo after resuming',
    (tester) async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final now = DateTime.now().toUtc();
      final date = CivilDate.fromDateTime(now);
      final shift = ScheduleItem(
        id: 'test-large',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.callOut,
        title: 'Synthetic shift',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 0, endMinute: 1439)],
      );
      await ScheduleRepository(db).save(shift);
      await WorkSessionRepository(db).startScheduled(
        shift,
        date,
        startedAt: now.subtract(const Duration(minutes: 3)),
      );
      await _mount(
        tester,
        const Size(360, 740),
        db,
        Consumer(
          builder: (context, ref, _) => Scaffold(
            body: TextButton(
              onPressed: () => showScheduleDetails(context, ref, shift),
              child: const Text('Open shift'),
            ),
          ),
        ),
      );
      await _action(tester, 'Open shift');
      await _action(tester, 'Pause shift');
      await _action(tester, 'Resume shift');
      await _action(tester, 'Finish call-out', tap: false);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('schedule-details-more-actions')),
        140,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await _action(tester, 'More actions');
      expect(find.text('Edit shift'), findsOneWidget);
      expect(find.text('Undo start'), findsNothing);
      // Let Drift deliver its zero-delay stream cancellation before teardown.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    },
  );
}
