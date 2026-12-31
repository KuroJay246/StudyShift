import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/application/schedule_queries.dart';
import 'package:shift_study/data/hour_evidence_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/domain/hour_evidence.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/schedule_engine.dart';
import 'package:shift_study/platform/widget_snapshot.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/hour_reconciliation_page.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

const day = CivilDate(2028, 2, 29);
DateTime now() => DateTime.utc(2028, 2, 29, 20);
Future<String> snapshot(ScheduleDatabase db) async =>
    WidgetSnapshot.forSchedule(
      items: await ScheduleRepository(db).getItems(),
      queries: ScheduleQueries(const ScheduleEngine()),
      now: now(),
      workSessions: await WorkSessionRepository(db).getAll(),
      overtimeAdjustments: await WorkOvertimeRepository(db).getAll(),
    ).encode();

void main() {
  late ScheduleDatabase db;
  late HourEvidenceRepository repo;
  late ProviderContainer container;
  setUp(() {
    db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    repo = HourEvidenceRepository(db);
    container = ProviderContainer(
      overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
    );
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });
  Future<void> open(WidgetTester t, Widget page, {double scale = 1}) async {
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: scale,
            maxScaleFactor: scale,
            child: child!,
          ),
          home: Scaffold(body: page),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> seed() async {
    final shift = ScheduleItem(
      id: 's',
      title: 'Example shift',
      startDate: day,
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      employerName: 'A',
      timeZoneId: 'Etc/UTC',
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 840)],
    );
    await ScheduleRepository(db).save(shift);
    final sessions = WorkSessionRepository(db);
    await sessions.startScheduled(
      shift,
      day,
      startedAt: DateTime.utc(2028, 2, 29, 8),
    );
    await sessions.finishScheduledOccurrence(
      shift,
      day,
      finishedAt: DateTime.utc(2028, 2, 29, 14),
    );
  }

  HourDocument record(bool manual) => HourDocument(
    id: manual ? 'm' : 's',
    revision: 1,
    employer: 'A',
    start: day,
    end: day,
    source: manual ? EvidenceSource.instruction : EvidenceSource.statement,
    provider: manual ? '' : 'TimeForce',
    status: EvidenceStatus.recorded,
    partial: !manual,
    lines: [
      HourLine(
        id: 'L',
        link: occurrenceLink('s', day),
        date: day,
        category: HourCategory.regular,
        unit: HourUnit.worked,
        quantity: HourQuantity.decimal(manual ? '3' : '6'),
      ),
    ],
  );

  testWidgets(
    'reconciliation retry fits a short window without inventing hours',
    (t) async {
      await t.binding.setSurfaceSize(const Size(320, 208));
      addTearDown(() => t.binding.setSurfaceSize(null));
      var reads = 0;
      final isolated = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(db),
          scheduleItemsProvider.overrideWith(
            (_) => ++reads == 1
                ? Stream.error(StateError('synthetic-record-error'))
                : Stream.value(const <ScheduleItem>[]),
          ),
        ],
      );
      addTearDown(isolated.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: isolated,
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2),
                padding: const EdgeInsets.only(bottom: 24),
              ),
              child: child!,
            ),
            home: HourReconciliationPage(start: day, end: day, clock: now),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Calculated hours'), findsNothing);
      expect(find.textContaining('synthetic-record-error'), findsNothing);
      final retry = find.text('Try again');
      await t.ensureVisible(retry);
      await t.pumpAndSettle();
      expect(retry.hitTestable(), findsOneWidget);
      await t.tap(retry);
      await t.pumpAndSettle();
      expect(reads, 2);
      expect(find.text('Unable to load hours.'), findsNothing);
      await t.scrollUntilVisible(
        find.text('Calculated hours'),
        75,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.pumpAndSettle();
      expect(find.text('Calculated hours'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A1 M1 R2 R8 Work, shift and widget stay at six hours after independent evidence',
    (t) async {
      await seed();
      final before = await snapshot(db);
      Future<List<Object>> adjustments() async => [
        for (final a in await WorkOvertimeRepository(db).getAll())
          (
            a.shiftItemId,
            a.occurrenceDate,
            a.minutes,
            a.isCompleted,
            a.completedAt,
            a.mealAllowanceReceived,
            a.doubleDay,
            a.submissionStatus,
          ),
      ];
      final original = await adjustments();
      expect(original, hasLength(1));
      await repo.save(record(true));
      await repo.save(record(false));
      await open(t, WorkPage(clock: now));
      expect(find.text('6h'), findsWidgets);
      await press(t, find.text('Hours worked'));
      await press(t, find.text('Reconcile hours'));
      await press(t, find.text('Calculated hours'));
      await press(t, find.text('Open shift details'));
      await t.scrollUntilVisible(
        find.text('Reconcile hours'),
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await press(t, find.text('Reconcile hours'));
      await t.scrollUntilVisible(
        find.text('TimeForce minus manual'),
        350,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('+3h'), findsOneWidget);
      expect(find.text('0h'), findsWidgets);
      expect(await snapshot(db), before);
      expect(
        (await WorkSessionRepository(
          db,
        ).getAll()).single.workedDurationAt(now()).inMinutes,
        360,
      );
      expect(await adjustments(), original);
    },
  );
  testWidgets(
    'R10 U1 review, drill down and remove safely with enlarged text',
    (t) async {
      t.view.physicalSize = const Size(320, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await seed();
      await repo.save(record(false));
      await open(
        t,
        const HourReconciliationPage(start: day, end: day, clock: now),
        scale: 2,
      );
      Future<void> findRow(String label) async {
        await t.scrollUntilVisible(
          find.text(label),
          280,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        await press(t, find.text(label));
      }

      await findRow('Matched (1)');
      await findRow('Review locally');
      await press(t, find.text('Save review'));
      expect(
        (await repo.getAll()).single.lines.single.review!.status,
        ReviewStatus.reviewed,
      );
      await findRow('Remove');
      await press(t, find.text('Cancel'));
      expect((await repo.getAll()).single.revision, 2);
      await findRow('Remove');
      await press(
        t,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Remove'),
        ),
      );
      expect(await repo.getAll(includeHistory: true), isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
