import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/hour_evidence.dart';

void main() {
  test('decimal evidence preserves precision without payroll rounding', () {
    final value = HourQuantity.decimal('2.250');
    expect(value.original, '2.250');
    expect(value.display, '2h 15m');
    expect(value.ticks, HourQuantity.hm('2', '15').ticks);
    expect(HourQuantity.decimal('0.000001').ticks, 60);
    expect(HourQuantity.hm('0', '0').ticks, 0);
    for (final input in ['-1', '2.1234567', '1e2', '', '0.2.3']) {
      expect(() => HourQuantity.decimal(input), throwsFormatException);
    }
    expect(() => HourQuantity.hm('1', '60'), throwsFormatException);
  });
}
