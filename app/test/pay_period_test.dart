import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/pay_period.dart';
import 'package:shift_study/domain/schedule.dart';

void main() {
  test('Every date belongs to exactly one adjacent pay period', () {
    for (final p in [
      const PayPeriod(PayCycle.monthly),
      const PayPeriod(PayCycle.twiceMonthly),
      const PayPeriod(PayCycle.weekly, CivilDate(2027, 1, 3)),
      const PayPeriod(PayCycle.biweekly, CivilDate(2027, 1, 3)),
    ]) {
      final saved = PayPeriod.decode(p.encode());
      expect(saved.encode(), p.encode());
      for (var i = 0; i < 500; i++) {
        final d = const CivilDate(2026, 12, 1).addDays(i);
        final start = saved.startFor(d);
        final end = saved.endFor(start);
        expect(start.compareTo(d) <= 0 && end.compareTo(d) >= 0, true);
        expect(saved.startFor(end.addDays(1)), end.addDays(1));
        expect(
          saved.endFor(saved.startFor(start.addDays(-1))),
          start.addDays(-1),
        );
      }
    }
  });
  test('Twice a month includes leap days and the 31st', () {
    const p = PayPeriod(PayCycle.twiceMonthly);
    expect(
      p.endFor(const CivilDate(2028, 2, 16)),
      const CivilDate(2028, 2, 29),
    );
    expect(
      p.endFor(const CivilDate(2026, 12, 16)),
      const CivilDate(2026, 12, 31),
    );
    expect(PayPeriod.decode('weekly|2027-02-30').cycle, PayCycle.monthly);
  });
  test('Biweekly stays aligned on either side of the chosen date', () {
    const p = PayPeriod(PayCycle.biweekly, CivilDate(2027, 1, 3));
    expect(
      p.startFor(const CivilDate(2027, 1, 2)),
      const CivilDate(2026, 12, 20),
    );
    expect(
      p.startFor(const CivilDate(2027, 1, 16)),
      const CivilDate(2027, 1, 3),
    );
  });
}
