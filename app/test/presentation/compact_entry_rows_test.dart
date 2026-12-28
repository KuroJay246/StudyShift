import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/schedule_format.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

Future<Finder> _showEntry(
  WidgetTester tester,
  Widget page,
  ScheduleItem item,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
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
  await ScheduleRepository(database).save(item);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(body: page),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final title = find.text(item.title);
  await tester.ensureVisible(title);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final row = find.ancestor(of: title, matching: find.byType(InkWell));
  expect(row, findsOneWidget);
  expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
  final labels = MaterialLocalizations.of(tester.element(title));
  final date = item.startDate.toDateTime();
  final dateText = date.year == DateTime.now().year
      ? labels.formatMediumDate(date)
      : labels.formatFullDate(date);
  final dateTarget = find.descendant(of: row, matching: find.text(dateText));
  expect(dateTarget, findsOneWidget);
  expect(
    find.bySemanticsLabel(
      RegExp(
        '${RegExp.escape(labels.formatFullDate(date))}.*'
        '${RegExp.escape(item.title)}',
        dotAll: true,
      ),
    ),
    findsOneWidget,
  );
  return dateTarget;
}

void main() {
  testWidgets('personal plans show the date and place in one row', (
    tester,
  ) async {
    final date = await _showEntry(
      tester,
      const PlansPage(),
      ScheduleItem(
        id: 'plan-entry',
        kind: ScheduleKind.personal,
        title: 'Synthetic appointment',
        location: 'North entrance',
        startDate: CivilDate.fromDateTime(DateTime.now()).addDays(1),
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 640)],
        timeZoneId: 'America/Barbados',
      ),
    );
    final row = find.ancestor(of: date, matching: find.byType(InkWell));
    expect(
      find.descendant(of: row, matching: find.text('North entrance')),
      findsOneWidget,
    );
  });

  testWidgets('one upcoming shift row opens details from its date', (
    tester,
  ) async {
    final shift = ScheduleItem(
      id: 'split-entry',
      kind: ScheduleKind.work,
      title: 'Synthetic split shift',
      startDate: CivilDate.fromDateTime(DateTime.now()).addDays(1),
      intervals: [
        EventInterval.sameDay(startMinute: 480, endMinute: 600),
        EventInterval.sameDay(startMinute: 780, endMinute: 960),
      ],
      reportingInstruction: 'Synthetic dispatch desk',
      timeZoneId: 'America/Barbados',
    );
    final date = await _showEntry(tester, const WorkPage(), shift);
    final row = find.ancestor(of: date, matching: find.byType(InkWell));
    final times = find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            [true, false].any(
              (use24) =>
                  widget.data ==
                  shift.intervals
                      .map((part) => formatInterval(part, use24Hour: use24))
                      .join('\n'),
            ),
      ),
    );
    expect(times, findsOneWidget);
    expect(find.textContaining('Synthetic dispatch desk'), findsNothing);
    await tester.ensureVisible(date);
    await tester.tap(date);
    await tester.pumpAndSettle();
    expect(find.textContaining('Synthetic dispatch desk'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('past study rows keep an accessible date and title', (
    tester,
  ) async {
    await _showEntry(
      tester,
      const StudyPage(),
      ScheduleItem(
        id: 'past-entry',
        kind: ScheduleKind.classSession,
        title: 'Synthetic applied mathematics seminar',
        startDate: CivilDate.fromDateTime(DateTime.now()).addDays(-1),
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 690)],
        timeZoneId: 'America/Barbados',
      ),
    );
    expect(find.text('Past classes'), findsOneWidget);
  });
}
