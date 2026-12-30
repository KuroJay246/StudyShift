import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/pay_period.dart';
import 'package:shift_study/domain/pay_profile.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/pay_profile_editor.dart';

final _now = DateTime.utc(2031, 3, 7, 13);

PayProfile _prior() => PayProfile(
  id: 'sample-job',
  revision: 3,
  state: ProfileState.draft,
  employer: 'Workshop A',
  contract: 'Weekend',
  currency: 'CAD',
  zone: 'UTC',
  effective: const CivilDate(2031, 4, 5),
  createdAt: _now,
  evidence: const {
    PayRule.hourly: RuleConfidence.confirmed,
    PayRule.overtime: RuleConfidence.reported,
  },
  hourly: '18.34500',
  overtime: '1.25',
  allowances: const {'Travel': '7.25'},
  cycle: const PayPeriod(PayCycle.biweekly, CivilDate(2031, 1, 6)),
  lagDays: 3,
)..validate();

Future<void> _open(
  WidgetTester t,
  Future<void> Function(PayProfile) save, {
  PayProfile? old,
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
                builder: (_) => PayProfileEditor(
                  existing: old,
                  employers: const ['Workshop A', 'Workshop B'],
                  clock: () => _now,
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

Finder _key(String label) => find.byKey(ValueKey(label));

Future<void> _press(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> _type(WidgetTester t, String label, String value) async {
  final target = find.descendant(
    of: _key(label),
    matching: find.byType(TextFormField),
  );
  await t.ensureVisible(target);
  await t.enterText(target, value);
  await t.pumpAndSettle();
}

Future<void> _pick(WidgetTester t, String field, String value) async {
  await _press(t, _key(field));
  await _press(
    t,
    find.descendant(of: find.byType(BottomSheet), matching: find.text(value)),
  );
}

void main() {
  testWidgets(
    'new local draft needs explicit scope and keeps optional rules unset',
    (t) async {
      final saved = <PayProfile>[];
      await _open(t, (p) async => saved.add(p));
      await _press(t, _key('profile-preview'));
      expect(find.text('Enter the employer.'), findsOneWidget);
      await _pick(t, 'Choose an employer', 'Workshop B');
      await _type(t, 'Job or contract', 'Evening');
      await _pick(t, 'Work time zone', 'UTC');
      await _press(t, _key('Effective date'));
      await _press(t, find.text('OK'));
      await _type(t, 'Currency code (3 letters)', 'eur');
      await _type(t, 'Hourly rate', '13.5678');
      await _pick(t, 'Hourly evidence', 'Provisional');
      await _press(t, _key('profile-preview'));
      expect(find.text('Hourly · Provisional'), findsOneWidget);
      await _press(t, find.text('Keep editing'));
      expect(saved, isEmpty);
      await _press(t, _key('profile-preview'));
      await _press(t, _key('profile-save'));
      final draft = saved.single;
      expect(draft.state, ProfileState.draft);
      expect(draft.revision, 1);
      expect(draft.employer, 'Workshop B');
      expect(draft.contract, 'Evening');
      expect(draft.zone, 'UTC');
      expect(draft.effective, const CivilDate(2031, 3, 7));
      expect(draft.currency, 'EUR');
      expect(draft.hourly, '13.5678');
      expect(draft.confidence(PayRule.hourly), RuleConfidence.provisional);
      expect(draft.thresholdScope, ThresholdScope.unknown);
      expect(draft.minimumMinutes, isNull);
      expect(draft.cycle, isNull);
      expect(draft.allowances, isEmpty);
      expect(draft.creditScope, CreditScope.unknown);
      expect(draft.callOut, isEmpty);
    },
  );

  testWidgets(
    'large text edits reset only affected evidence and preserve unrelated settings',
    (t) async {
      t.view.physicalSize = const Size(320, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final saved = <PayProfile>[];
      final old = _prior();
      await _open(t, (p) async => saved.add(p), old: old, scale: 2);
      expect(_key('Employer'), findsNothing);
      expect(_key('Work time zone'), findsNothing);
      t.view.viewInsets = const FakeViewPadding(bottom: 250);
      await _type(t, 'Hourly rate', '19.045');
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      await _press(t, find.text('Overtime and breaks'));
      await _pick(t, 'Extra time credit', 'Each extra block');
      await _type(t, 'Remaining minutes (1–59)', '60');
      await _press(t, _key('profile-preview'));
      expect(find.textContaining('between 1 and 59'), findsOneWidget);
      await _type(t, 'Remaining minutes (1–59)', '25');
      await _pick(t, 'Rounding evidence', 'Provisional');
      await _press(t, _key('profile-preview'));
      await _press(t, _key('profile-save'));
      expect(t.takeException(), isNull);
      final draft = saved.single;
      expect(draft.id, old.id);
      expect(draft.revision, 4);
      expect(draft.hourly, '19.045');
      expect(draft.confidence(PayRule.hourly), RuleConfidence.pending);
      expect(draft.confidence(PayRule.overtime), RuleConfidence.reported);
      expect(draft.remainderMinutes, 25);
      expect(draft.creditScope, CreditScope.perBlock);
      expect(draft.confidence(PayRule.rounding), RuleConfidence.provisional);
      expect(draft.allowances, old.allowances);
      expect(draft.cycle?.encode(), old.cycle?.encode());
      expect(draft.lagDays, old.lagDays);
      expect(old.hourly, '18.34500');
    },
  );

  testWidgets('failure keeps edits and retry blocks a second save', (t) async {
    final pending = Completer<void>();
    final attempts = <PayProfile>[];
    await _open(t, (p) async {
      attempts.add(p);
      if (attempts.length == 1) throw StateError('synthetic');
      await pending.future;
    }, old: _prior());
    await _type(t, 'Hourly rate', '22.02');
    await _press(t, _key('profile-preview'));
    await _press(t, _key('profile-save'));
    expect(find.textContaining('Your edits are still here'), findsOneWidget);
    await _press(t, _key('profile-preview'));
    await _press(t, _key('profile-save'));
    expect(t.widget<FilledButton>(_key('profile-preview')).onPressed, isNull);
    pending.complete();
    await t.pumpAndSettle();
    expect(attempts.map((v) => v.id).toSet(), {'sample-job'});
    expect(attempts.map((v) => v.hourly), ['22.02', '22.02']);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets(
    'call-out minimum and payday choices stay explicit in a revision',
    (t) async {
      final saved = <PayProfile>[];
      await _open(t, (p) async => saved.add(p), old: _prior());
      await _press(t, find.text('Call-outs'));
      await _type(t, 'Hours', '3');
      await _type(t, 'Minutes', '10');
      await _pick(t, 'Minimum evidence', 'Owner-reported');
      await _type(t, 'Call-out multiplier', '1.75');
      await _pick(t, 'Call out evidence', 'Provisional');
      await _press(t, find.text('Pay period'));
      await _pick(t, 'Cycle', 'Twice a month');
      await _type(t, 'First half payday this month (1–31)', '23');
      await _type(t, 'Second half payday next month (1–31)', '5');
      await _pick(t, 'Cycle evidence', 'Source-confirmed');
      await _press(t, _key('profile-preview'));
      await _press(t, _key('profile-save'));
      final savedProfile = saved.single;
      expect(savedProfile.minimumMinutes, 190);
      expect(savedProfile.callOut, '1.75');
      expect(savedProfile.confidence(PayRule.minimum), RuleConfidence.reported);
      expect(
        savedProfile.confidence(PayRule.callOut),
        RuleConfidence.provisional,
      );
      expect(savedProfile.singleExtension, ExtensionRule.unknown);
      expect(savedProfile.cycle?.cycle, PayCycle.twiceMonthly);
      expect(savedProfile.cycle?.anchor, isNull);
      expect(savedProfile.lagDays, isNull);
      expect(savedProfile.firstPayDay, 23);
      expect(savedProfile.secondPayDay, 5);
    },
  );

  testWidgets('back cancels without writing the draft', (t) async {
    final saved = <PayProfile>[];
    await _open(t, (p) async => saved.add(p), old: _prior());
    await _type(t, 'Hourly rate', '13.42');
    await t.pageBack();
    await t.pumpAndSettle();
    await _press(t, find.text('Discard'));
    expect(saved, isEmpty);
    expect(find.text('Open'), findsOneWidget);
  });
}
