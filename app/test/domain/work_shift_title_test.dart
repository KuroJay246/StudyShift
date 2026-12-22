import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/work_details_text.dart';

void main() {
  test('hides separator-only roster suffixes without losing real labels', () {
    String display(String title, [String? employer]) => displayWorkShiftTitle(
      title: title,
      code: 'DA',
      employer: employer,
      codeMeaning: '—',
    );

    expect(display('DA - —'), 'DA');
    expect(display('Example DA - —', 'Example'), 'Example DA');
    expect(display('DA - ='), 'DA');
    expect(display('DA - Gate 1–3'), 'DA - Gate 1–3');
  });

  test('omits PDF time-only labels while keeping shift descriptions', () {
    for (final range in ['1600-0100', '1600-01 00', '16:00 – 01:00']) {
      expect(
        displayWorkShiftTitle(
          title: 'Example PM - $range',
          code: 'PM',
          employer: 'Example',
          codeMeaning: range,
        ),
        'Example PM',
      );
      expect(
        suggestWorkShiftTitle(code: 'PM', confirmedDescription: range),
        'PM',
      );
      expect(
        displayWorkShiftTitle(
          title: 'PM - $range',
          code: 'PM',
          employer: null,
          codeMeaning: range,
        ),
        'PM',
      );
    }
    expect(
      suggestWorkShiftTitle(
        code: 'PM',
        confirmedDescription: 'Overnight coverage 1600-0100',
      ),
      'PM - Overnight coverage 1600-0100',
    );
  });

  test('uses the roster code when details contain only references', () {
    expect(
      suggestWorkShiftTitle(
        code: 'VA',
        confirmedDescription: 'QQ2727; VS SHARED FLT DEP',
        references: const ['QQ2727'],
      ),
      'VA',
    );
  });

  test('appends a concise confirmed description to the roster code', () {
    expect(
      suggestWorkShiftTitle(
        code: 'PM',
        confirmedDescription: 'B6361; Overnight coverage',
        references: const ['B6361'],
      ),
      'PM - Overnight coverage',
    );
  });

  test('uses the saved employer profile before a generic roster code', () {
    expect(
      suggestWorkShiftTitle(
        employer: 'Example Employer',
        code: 'PM',
        confirmedDescription: 'Evening coverage',
      ),
      'Example Employer PM - Evening coverage',
    );
  });

  test(
    'shows the workplace, code, and confirmed meaning in the event title',
    () {
      expect(
        displayWorkShiftTitle(
          title: 'PM - Evening block',
          code: 'PM',
          employer: 'Example Employer',
          codeMeaning: 'Evening block',
        ),
        'Example Employer PM - Evening block',
      );
    },
  );

  test(
    'adds workplace and code to a code-only title without guessing meaning',
    () {
      expect(
        displayWorkShiftTitle(
          title: 'CD',
          code: 'CD',
          employer: 'Example Employer',
          codeMeaning: null,
        ),
        'Example Employer CD',
      );
    },
  );

  test('removes legacy assignment filler from a code-prefixed title', () {
    expect(
      displayWorkShiftTitle(
        title: 'A - Assign where needed',
        code: 'A',
        employer: null,
        codeMeaning: 'Assign where needed',
      ),
      'A',
    );
  });

  test('keeps the saved workplace and code when removing legacy filler', () {
    expect(
      displayWorkShiftTitle(
        title: 'A - Assign where',
        code: 'A',
        employer: 'Example Employer',
        codeMeaning: 'Assign where',
      ),
      'Example Employer A',
    );
  });

  test(
    'keeps the known title wording while normalizing a duplicate prefix',
    () {
      expect(
        displayWorkShiftTitle(
          title: 'Example Employer PM - Evening block',
          code: 'PM',
          employer: 'Example Employer',
          codeMeaning: 'Evening block',
        ),
        'Example Employer PM - Evening block',
      );
    },
  );

  test('upgrades a legacy description-only generated title from metadata', () {
    expect(
      displayWorkShiftTitle(
        title: 'Evening block',
        code: 'PM',
        employer: 'Example Employer',
        codeMeaning: 'Evening block',
      ),
      'Example Employer PM - Evening block',
    );
  });

  test('removes generic operational filler', () {
    expect(
      suggestWorkShiftTitle(
        code: 'A',
        confirmedDescription: 'Assign where needed',
      ),
      'A',
    );
  });

  test('cleans separators around remaining descriptions', () {
    expect(
      suggestWorkShiftTitle(
        code: 'AL',
        confirmedDescription: ': Morning block / QQ847',
        references: const ['QQ847'],
      ),
      'AL - Morning block',
    );
  });

  test('falls back to a generic title when the roster code is blank', () {
    expect(
      suggestWorkShiftTitle(code: '', confirmedDescription: 'Flight QQ847'),
      'Work shift',
    );
  });

  test('keeps the confirmed meaning in older generated work titles', () {
    expect(
      displayWorkShiftTitle(
        title: 'Example Employer VC - Example Carrier / Example Airways',
        code: 'VC',
        employer: 'Example Employer',
        codeMeaning: 'Example Carrier / Example Airways',
      ),
      'Example Employer VC - Example Carrier / Example Airways',
    );
  });

  test('preserves a user-authored work title', () {
    expect(
      displayWorkShiftTitle(
        title: 'Airport opening team',
        code: 'AM',
        employer: 'Example Employer',
        codeMeaning: null,
      ),
      'Airport opening team',
    );
  });

  test('preserves an authored title with the generated-looking prefix when metadata differs', () {
    expect(
      displayWorkShiftTitle(
        title: 'Example Employer VC - Night coverage',
        code: 'VC',
        employer: 'Example Employer',
        codeMeaning: 'Example Carrier / Example Airways',
      ),
      'Example Employer VC - Night coverage',
    );
  });
}
