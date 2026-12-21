import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/work_details_text.dart';

void main() {
  test('legacy roster labels are shown as general work details', () {
    expect(
      generalizeWorkDetails(
        'Ramp duties · Flights: AB123, CD456 · Flight references: EF789',
      ),
      'Ramp duties · References: AB123, CD456 · References: EF789',
    );
  });

  test('ordinary work details are left unchanged', () {
    const details = 'Warehouse receiving · Team B';
    expect(generalizeWorkDetails(details), details);
  });
}
