import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/hour_evidence.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/hour_entry_page.dart';

const day = CivilDate(2028, 2, 14);
const employer = 'Example A';

HourFact fact(String title, String company) => HourFact(
  link: occurrenceLink(title, day),
  date: day,
  employer: company,
  title: title,
  status: 'Completed',
  pending: false,
  scheduledMinutes: 60,
  values: const {},
  explanation: const [],
  fingerprint: 'synthetic',
);

Future<void> openPage(
  WidgetTester t,
  Future<void> Function(HourDocument) save, {
  bool statement = false,
  HourDocument? existing,
  double scale = 1,
}) async {
  await t.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: scale,
        maxScaleFactor: scale,
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => HourEntryPage(
                  employer: employer,
                  start: day,
                  end: day,
                  statement: statement,
                  facts: [
                    fact('First', employer),
                    fact('Second', employer),
                    fact('Third', 'Example B'),
                  ],
                  existing: existing,
                  onSave: save,
                ),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('Open'));
  await t.pumpAndSettle();
}

Finder key(String id) => find.byKey(ValueKey(id));

Future<void> press(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> type(WidgetTester t, String id, String text) async {
  final target = key(id);
  await t.ensureVisible(target);
  await t.enterText(target, text);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('manual decimal preview keeps exact source and explicit link', (
    t,
  ) async {
    HourDocument? saved;
    await openPage(t, (doc) async {
      saved = doc;
    });
    await press(t, key('format-0'));
    await press(t, find.text('Decimal hours'));
    await type(t, 'decimal-0', '2.25');
    expect(find.textContaining('2h 15m'), findsOneWidget);
    await press(t, key('link-0'));
    expect(find.text('Third'), findsNothing);
    await press(t, find.text('Second'));
    await press(t, key('save-hours'));
    expect(saved, isNull);
    await press(t, key('confirm-hours'));
    expect(saved!.lines.single.link, occurrenceLink('Second', day));
    expect(saved!.lines.single.quantity!.original, '2.25');
    expect(saved!.status, EvidenceStatus.recorded);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('statement keeps separate repeated lines on a narrow screen', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    HourDocument? saved;
    await openPage(
      t,
      (doc) async {
        saved = doc;
      },
      statement: true,
      scale: 2,
    );
    await type(t, 'label-0', 'Regular');
    await type(t, 'hours-0', '1');
    await press(t, key('add-line'));
    await type(t, 'label-1', 'Regular');
    t.view.viewInsets = const FakeViewPadding(bottom: 260);
    await type(t, 'hours-1', '1');
    await type(t, 'minutes-1', '0');
    await press(t, key('save-hours'));
    t.view.resetViewInsets();
    await t.pumpAndSettle();
    await press(t, key('confirm-hours'));
    expect(saved!.provider, 'TimeForce');
    expect(saved!.source, EvidenceSource.statement);
    expect(saved!.lines.map((line) => line.id).toSet(), hasLength(2));
    expect(saved!.lines.every((line) => line.link == null), isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('blank differs from explicit zero and edits preserve IDs', (
    t,
  ) async {
    HourDocument? saved;
    await openPage(t, (doc) async {
      saved = doc;
    });
    await press(t, key('save-hours'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(saved, isNull);
    await type(t, 'hours-0', '0');
    await press(t, key('draft-hours'));
    await press(t, key('confirm-hours'));
    final original = saved!;
    expect(original.status, EvidenceStatus.draft);
    expect(original.lines.single.quantity, isNotNull);
    await openPage(t, (doc) async {
      saved = doc;
    }, existing: original);
    await type(t, 'minutes-0', '20');
    await press(t, key('save-hours'));
    await press(t, key('confirm-hours'));
    expect(saved!.id, original.id);
    expect(saved!.lines.single.id, original.lines.single.id);
    expect(saved!.revision, original.revision + 1);
    expect(original.status, EvidenceStatus.draft);
  });

  testWidgets('failed save keeps input and prevents a second submission', (
    t,
  ) async {
    final pending = Completer<void>();
    int attempts = 0;
    await openPage(t, (doc) {
      attempts++;
      return pending.future;
    });
    await type(t, 'hours-0', '3');
    await press(t, key('save-hours'));
    await t.tap(key('confirm-hours'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    await t.tap(key('save-hours'), warnIfMissed: false);
    expect(attempts, 1);
    pending.completeError(const FormatException('Review overlap'));
    await t.pumpAndSettle();
    expect(find.textContaining('Review overlap'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await press(t, find.text('Keep editing'));
    expect(find.byType(HourEntryPage), findsOneWidget);
  });
  testWidgets(
    'amending a manual link can restore whole period without losing review',
    (t) async {
      final review = const HourReview(
        status: ReviewStatus.reviewed,
        snapshot: 'v1',
      );
      final original = HourDocument(
        id: 'record',
        revision: 3,
        employer: employer,
        start: day,
        end: day.addDays(5),
        source: EvidenceSource.instruction,
        status: EvidenceStatus.recorded,
        issued: day.addDays(-1),
        lines: [
          HourLine(
            id: 'line',
            date: day,
            link: occurrenceLink('First', day),
            review: review,
            quantity: HourQuantity.hm('2', '30'),
            category: HourCategory.regular,
            unit: HourUnit.worked,
          ),
        ],
      );
      HourDocument? result;
      await openPage(t, (doc) async {
        result = doc;
      }, existing: original);
      await press(t, key('link-0'));
      await press(t, find.text('Leave unallocated'));
      await press(t, key('save-hours'));
      await press(t, key('confirm-hours'));
      expect(result!.revision, 4);
      expect(result!.issued, original.issued);
      expect(result!.lines.single.link, isNull);
      expect(result!.lines.single.date, isNull);
      expect(result!.lines.single.review, same(review));
      expect(original.lines.single.link, isNotNull);
    },
  );

  testWidgets(
    'statement permits a missing quantity and preserves supplied text',
    (t) async {
      HourDocument? result;
      await openPage(t, (doc) async {
        result = doc;
      }, statement: true);
      await press(t, find.text('Partial statement'));
      await press(t, find.text('Line type'));
      await press(t, find.text(LineRole.total.label));
      await type(t, 'label-0', 'Total');
      await type(t, 'rate-0', '1.500');
      await press(t, key('save-hours'));
      expect(find.textContaining('Not supplied'), findsOneWidget);
      await press(t, key('confirm-hours'));
      expect(result!.lines.single.role, LineRole.total);
      expect(result!.lines.single.quantity, isNull);
      expect(result!.lines.single.rate, '1.500');
      expect(result!.partial, isTrue);
    },
  );
}
