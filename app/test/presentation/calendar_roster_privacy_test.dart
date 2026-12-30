import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/domain/roster_association.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/presentation/screens/calendar_export_page.dart';

void main() {
  testWidgets(
    'calendar excludes linked names by default and never shares stale links',
    (tester) async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final date = CivilDate.fromDateTime(
        DateTime.now().add(const Duration(days: 2)),
      );
      final window = EventInterval.sameDay(startMinute: 540, endMinute: 600);
      const manual = 'Example manual';
      for (final label in ['Current', 'Old']) {
        final name = 'Example $label';
        await ScheduleRepository(db).save(
          ScheduleItem(
            id: label,
            title: 'Example shift $label',
            kind: ScheduleKind.work,
            employerName: 'Workshop A',
            code: 'WX',
            startDate: date,
            intervals: [window],
            timeZoneId: 'UTC',
            coworkers: [name, manual],
          ),
        );
        await WorkOccurrenceCoworkerRepository(db).restoreItems([
          WorkOccurrenceCoworkers(
            shiftItemId: label,
            occurrenceDate: date,
            rosterCode: 'WX',
            originalRosterCode: label == 'Old' ? 'WY' : 'WX',
            employerName: 'Workshop A',
            coworkers: [name],
            associations: [
              RosterAssociation(
                workerKey: 'example-$label',
                name: name,
                code: 'WW',
                definitionId: 'other',
                sourceDefinitionId: 'target',
                reason: 'Shared work',
                zone: 'UTC',
                shared: const ['REF-1'],
                confidence: AssociationConfidence.confirmed,
                intervals: [window],
                role: const AssignmentRole(role: OperationalRole.crew),
              ),
            ],
          ),
        ], replaceExisting: false);
      }
      const channel = MethodChannel('app.shiftstudy/export');
      final files = <List<String>>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final calendar = utf8
            .decode(call.arguments['bytes'] as Uint8List)
            .replaceAll(RegExp(r'\r?\n[ \t]'), '');
        expect(calendar, isNot(contains('REF-1')));
        files.add([
          for (final match in RegExp(
            r'X-SHIFT-STUDY-COWORKERS:([a-zA-Z0-9_\-]+)',
          ).allMatches(calendar))
            ...(jsonDecode(
              utf8.decode(base64Url.decode(base64Url.normalize(match[1]!))),
            ) as List).cast<String>(),
        ]);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: CalendarExportPage()),
        ),
      );
      for (final include in [false, true]) {
        await tester.tap(find.text('Save .ics file'));
        await tester.pumpAndSettle();
        final option = find.byType(CheckboxListTile);
        expect(tester.widget<CheckboxListTile>(option).value, isFalse);
        if (include) {
          await tester.tap(option);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
      }
      expect(files.first, unorderedEquals([manual, manual]));
      expect(files.last, unorderedEquals([manual, manual, 'Example Current']));
      expect(
        (await ScheduleRepository(
          db,
        ).getItems()).every((item) => item.coworkers.length == 2),
        isTrue,
      );
    },
  );
}
