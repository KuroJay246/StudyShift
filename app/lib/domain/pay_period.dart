import 'schedule.dart';

enum PayCycle { monthly, twiceMonthly, weekly, biweekly }

class PayPeriod {
  const PayPeriod(this.cycle, [this.anchor]);
  final PayCycle cycle;
  final CivilDate? anchor;

  static PayPeriod decode(String? value) {
    const fallback = PayPeriod(PayCycle.monthly);
    if (value == null) return fallback;
    final parts = value.split('|');
    if (parts.length == 1 && parts.first == 'twiceMonthly') {
      return const PayPeriod(PayCycle.twiceMonthly);
    }
    if (parts.length != 2) return fallback;
    final date = DateTime.tryParse(parts.last);
    if (date == null) return fallback;
    final start = CivilDate.fromDateTime(date);
    if (!start.isValid || start.toString() != parts.last) return fallback;
    return switch (parts.first) {
      'weekly' => PayPeriod(PayCycle.weekly, start),
      'biweekly' => PayPeriod(PayCycle.biweekly, start),
      _ => fallback,
    };
  }

  String encode() => anchor == null ? cycle.name : '${cycle.name}|$anchor';

  CivilDate startFor(CivilDate date) {
    if (cycle == PayCycle.monthly) return CivilDate(date.year, date.month, 1);
    if (cycle == PayCycle.twiceMonthly) {
      return CivilDate(date.year, date.month, date.day <= 15 ? 1 : 16);
    }
    final a = anchor!;
    final days = DateTime.utc(
      date.year,
      date.month,
      date.day,
    ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
    return date.addDays(-(days % (cycle == PayCycle.weekly ? 7 : 14)));
  }

  CivilDate endFor(CivilDate start) => switch (cycle) {
    PayCycle.weekly => start.addDays(6),
    PayCycle.biweekly => start.addDays(13),
    PayCycle.twiceMonthly when start.day == 1 => CivilDate(
      start.year,
      start.month,
      15,
    ),
    _ => CivilDate(start.year, start.month, start.daysInMonth),
  };
}
