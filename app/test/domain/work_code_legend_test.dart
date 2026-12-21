import 'package:flutter_test/flutter_test.dart';

import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_code_legend.dart';

void main() {
  test(
    'workplace match excludes another employer but retains legacy codes',
    () {
      const named = WorkCodeLegend(
        id: 'synthetic-a-code',
        employer: 'Synthetic A',
        code: 'DA',
      );
      const legacy = WorkCodeLegend(id: 'legacy-code', code: 'DA');

      expect(named.matchesWorkplace(' synthetic a '), isTrue);
      expect(named.matchesWorkplace('Synthetic B'), isFalse);
      expect(legacy.matchesWorkplace('Synthetic B'), isTrue);
      expect(named.matchesWorkplace(null), isTrue);
    },
  );

  test('effective-period coverage requires both roster endpoints', () {
    const saved = WorkCodeLegend(
      id: 'synthetic-q7',
      code: 'Q7',
      timeWindows: [WorkCodeTimeWindow(startMinute: 480, endMinute: 960)],
      effectiveStartDate: CivilDate(2026, 11, 1),
      effectiveEndDate: CivilDate(2026, 11, 30),
    );

    expect(
      saved.coversPeriod(CivilDate(2026, 11, 10), CivilDate(2026, 11, 20)),
      isTrue,
    );
    expect(
      saved.coversPeriod(CivilDate(2026, 12, 1), CivilDate(2026, 12, 15)),
      isFalse,
    );
  });

  test('date-specific definition overrides a general code definition', () {
    const fallback = WorkCodeLegend(
      id: 'va-general',
      employer: 'Synthetic employer',
      code: 'VA',
      assignmentDetails: 'Earlier general assignment',
      timeWindows: [WorkCodeTimeWindow(startMinute: 720, endMinute: 1200)],
    );
    const december = WorkCodeLegend(
      id: 'va-december',
      employer: 'Synthetic employer',
      code: 'VA',
      assignmentDetails: 'New December assignment',
      effectiveStartDate: CivilDate(2026, 12, 1),
      effectiveEndDate: CivilDate(2026, 12, 15),
      timeWindows: [WorkCodeTimeWindow(startMinute: 840, endMinute: 1200)],
    );

    expect(fallback.canCoexistAsGeneralAndDatedVariant(december), isTrue);
    expect(december.canCoexistAsGeneralAndDatedVariant(fallback), isTrue);
    expect(
      selectEffectiveWorkCodeDefinition([
        fallback,
        december,
      ], const CivilDate(2026, 12, 2)),
      same(december),
    );
    expect(
      selectEffectiveWorkCodeDefinition([
        fallback,
        december,
      ], const CivilDate(2026, 11, 30)),
      same(fallback),
    );
  });

  test('two different dated definitions remain ambiguous', () {
    const first = WorkCodeLegend(
      id: 'va-first',
      code: 'VA',
      effectiveStartDate: CivilDate(2026, 12, 1),
      effectiveEndDate: CivilDate(2026, 12, 15),
      timeWindows: [WorkCodeTimeWindow(startMinute: 840, endMinute: 1200)],
    );
    const second = WorkCodeLegend(
      id: 'va-second',
      code: 'VA',
      effectiveStartDate: CivilDate(2026, 12, 1),
      effectiveEndDate: CivilDate(2026, 12, 15),
      timeWindows: [WorkCodeTimeWindow(startMinute: 720, endMinute: 1200)],
    );

    expect(
      selectEffectiveWorkCodeDefinition([
        first,
        second,
      ], const CivilDate(2026, 12, 2)),
      isNull,
    );
  });

  test('later roster reuses latest prior code until a new one replaces it', () {
    const old = WorkCodeLegend(
      id: 'old-da',
      code: 'DA',
      effectiveStartDate: CivilDate(2026, 11, 16),
      effectiveEndDate: CivilDate(2026, 11, 30),
      timeWindows: [WorkCodeTimeWindow(startMinute: 480, endMinute: 960)],
    );
    const latest = WorkCodeLegend(
      id: 'latest-da',
      code: 'DA',
      effectiveStartDate: CivilDate(2026, 12, 1),
      effectiveEndDate: CivilDate(2026, 12, 15),
      timeWindows: [WorkCodeTimeWindow(startMinute: 540, endMinute: 1020)],
    );
    const replacement = WorkCodeLegend(
      id: 'new-da',
      code: 'DA',
      effectiveStartDate: CivilDate(2026, 12, 16),
      effectiveEndDate: CivilDate(2026, 12, 31),
      timeWindows: [WorkCodeTimeWindow(startMinute: 600, endMinute: 1080)],
    );
    expect(
      selectCurrentRosterWorkCodeDefinition([
        old,
        latest,
      ], const CivilDate(2026, 12, 16)),
      same(latest),
    );
    expect(
      selectCurrentRosterWorkCodeDefinition([
        old,
        latest,
        replacement,
      ], const CivilDate(2026, 12, 16)),
      same(replacement),
    );
    expect(
      selectCurrentRosterWorkCodeDefinition([
        latest,
      ], const CivilDate(2026, 11, 20)),
      isNull,
    );
  });

  test('equally recent saved code meanings require review', () {
    const first = WorkCodeLegend(
      id: 'first-da',
      code: 'DA',
      effectiveStartDate: CivilDate(2026, 12, 1),
      effectiveEndDate: CivilDate(2026, 12, 15),
      timeWindows: [WorkCodeTimeWindow(startMinute: 480, endMinute: 960)],
    );
    const second = WorkCodeLegend(
      id: 'second-da',
      code: 'DA',
      effectiveStartDate: CivilDate(2026, 12, 1),
      effectiveEndDate: CivilDate(2026, 12, 15),
      timeWindows: [WorkCodeTimeWindow(startMinute: 600, endMinute: 1020)],
    );
    expect(
      selectCurrentRosterWorkCodeDefinition([
        first,
        second,
      ], const CivilDate(2026, 12, 16)),
      isNull,
    );
  });
}
