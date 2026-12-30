import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../domain/academic_term.dart';
import '../domain/hour_evidence.dart';
import '../domain/pay_profile.dart';
import '../domain/roster_association.dart';
import '../domain/schedule.dart';
import '../domain/supervisor_profile.dart';
import '../domain/work_code_legend.dart';
import '../domain/work_overtime.dart';
import '../domain/work_occurrence_coworkers.dart';
import '../domain/work_session.dart';
import '../domain/widget_configuration_profile.dart';
import 'schedule_import_history_repository.dart';
import 'hour_evidence_repository.dart';
import 'pay_profile_repository.dart';

class ScheduleBackup {
  const ScheduleBackup({
    required this.createdAt,
    required this.items,
    this.workCodeLegends = const [],
    this.academicTerms = const [],
    this.supervisors = const [],
    this.overtimeAdjustments = const [],
    this.finishTimeCorrections = const [],
    this.occurrenceCoworkers = const [],
    this.workSessions = const [],
    this.hourDocuments = const [],
    this.payProfiles = const [],
    this.payAssignments = const [],
    this.importHistory = const [],
    this.preferences = const {},
    this.widgetProfiles = const [],
  });

  final DateTime createdAt;
  final List<ScheduleItem> items;
  final List<WorkCodeLegend> workCodeLegends;
  final List<AcademicTerm> academicTerms;
  final List<SupervisorProfile> supervisors;
  final List<WorkOvertimeAdjustment> overtimeAdjustments;
  final List<WorkFinishTimeCorrection> finishTimeCorrections;
  final List<WorkOccurrenceCoworkers> occurrenceCoworkers;
  final List<WorkSession> workSessions;
  final List<HourDocument> hourDocuments;
  final List<PayProfile> payProfiles;
  final List<PayAssignment> payAssignments;

  /// Legacy-only data decoded from backup versions 1 through 8.
  final List<ScheduleImportHistoryEntry> importHistory;

  /// Legacy-only data decoded from backup versions 1 through 8.
  final Map<String, String> preferences;

  /// Legacy-only data decoded from backup versions 1 through 8.
  final List<WidgetConfigurationProfile> widgetProfiles;
}

/// A portable, authenticated, passphrase-encrypted schedule backup.
///
/// New files contain schedule records and the related reference data needed to
/// restore them. Settings and widget setup are read only from older files so
/// those files remain importable; new files never include them.
class ScheduleBackupCodec {
  const ScheduleBackupCodec();

  static const maxBytes = 10 * 1024 * 1024;
  static const maxItems = 10000;
  // Tracked sessions retain the shift title and code as they were at start.
  // A later edit to the parent must not make that snapshot unreadable.
  static const _maxShiftText = 16384;
  static const _iterations = 600000;
  static const _saltBytes = 16;
  static const _format = 'shift-study-encrypted-backup';
  static const _payloadFormat = 'shift-study-schedule';

  /// Compares the complete portable event representation before restoring
  /// records linked by event ID. This prevents a merge from attaching backup
  /// relationships to a different local event that happens to reuse an ID.
  static bool eventContentsMatch(ScheduleItem left, ScheduleItem right) =>
      jsonEncode(_encodeItem(left)) == jsonEncode(_encodeItem(right));
  static const _ordinaryVersion = 11;
  static const _payFlagsVersion = 12;
  static const _hourEvidenceVersion = 13;
  static const _payProfileVersion = 14;
  static const _associationVersion = 15;
  static const _supportedVersions = {
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    _ordinaryVersion,
    _payFlagsVersion,
    _hourEvidenceVersion,
    _payProfileVersion,
    _associationVersion,
  };

  static String _aadFor(int version) => 'ShiftStudy.ScheduleBackup.v$version';

  Future<Uint8List> encode(
    List<ScheduleItem> items, {
    required String passphrase,
    DateTime? createdAt,
    List<WorkCodeLegend> workCodeLegends = const [],
    List<AcademicTerm> academicTerms = const [],
    List<SupervisorProfile> supervisors = const [],
    List<WorkOvertimeAdjustment> overtimeAdjustments = const [],
    List<WorkFinishTimeCorrection> finishTimeCorrections = const [],
    List<WorkOccurrenceCoworkers> occurrenceCoworkers = const [],
    List<WorkSession> workSessions = const [],
    List<HourDocument> hourDocuments = const [],
    List<PayProfile> payProfiles = const [],
    List<PayAssignment> payAssignments = const [],
  }) async {
    _validatePassphrase(passphrase);
    if (items.length > maxItems) {
      throw const FormatException('This schedule contains too many events.');
    }
    if (workCodeLegends.length > maxItems) {
      throw const FormatException(
        'This backup contains too many roster codes.',
      );
    }
    _checkItems(items);
    _checkTermReferences(items, academicTerms);
    _checkOvertimeReferences(items, overtimeAdjustments);
    _checkFinishTimeCorrectionReferences(items, finishTimeCorrections);
    _checkOccurrenceCoworkerReferences(items, occurrenceCoworkers);
    _checkWorkSessionReferences(items, workSessions);
    if (hourDocuments.length > maxItems) {
      throw const FormatException('Too many hour record revisions to back up.');
    }
    HourEvidenceRepository.validateHistory(hourDocuments);
    if (payProfiles.length > maxItems || payAssignments.length > maxItems) {
      throw const FormatException('Too many pay profile revisions to back up.');
    }
    PayProfileRepository.validateHistory(payProfiles, payAssignments);
    if (supervisors.length > 1000) {
      throw const FormatException(
        'This schedule contains too many supervisors.',
      );
    }
    final supervisorIds = <String>{};
    for (final profile in supervisors) {
      if (profile.id.trim().isEmpty ||
          profile.id.length > 256 ||
          profile.name.trim().isEmpty ||
          profile.name.trim().length > 256 ||
          profile.phone.trim().length > 128 ||
          profile.notes.trim().length > 2000 ||
          !supervisorIds.add(profile.id)) {
        throw const FormatException('Supervisor contacts are invalid.');
      }
    }
    final legendIds = <String>{};
    for (final entry in workCodeLegends) {
      if (!legendIds.add(entry.id)) {
        throw const FormatException(
          'Backup roster codes contain duplicate IDs.',
        );
      }
      entry.validateAssignmentRole();
      final windows = entry.timeWindows;
      if (entry.id.trim().isEmpty ||
          entry.id.length > 256 ||
          entry.employer.trim().length > 512 ||
          entry.code.trim().isEmpty ||
          entry.code.trim().length > 128 ||
          entry.assignmentDetails.trim().length > 4000 ||
          windows.length > 2 ||
          windows.any((window) => !window.isValid) ||
          !entry.hasValidLegacyTimeEndpoints ||
          (entry.effectiveStartDate != null &&
              !entry.effectiveStartDate!.isValid) ||
          (entry.effectiveEndDate != null &&
              !entry.effectiveEndDate!.isValid) ||
          (entry.effectiveStartDate != null &&
              entry.effectiveEndDate != null &&
              entry.effectiveStartDate!.compareTo(entry.effectiveEndDate!) >
                  0)) {
        throw const FormatException(
          'A saved shift-code definition is incomplete or unreadable. '
          'Review Work > Shift codes, then try again. No backup was written.',
        );
      }
    }
    // Older readers would silently drop a double day or reject a receipt
    // without extra minutes. Keep ordinary backups readable by those apps.
    final needsPayFlags = overtimeAdjustments.any(
      (entry) =>
          entry.doubleDay ||
          (entry.mealAllowanceReceived &&
              !entry.isCompleted &&
              entry.minutes == 0),
    );
    final hasAssociations =
        workCodeLegends.any((e) => e.assignmentRole != null) ||
        occurrenceCoworkers.any(
          (e) => e.historical || e.associations.isNotEmpty,
        );
    final version = hasAssociations
        ? _associationVersion
        : payProfiles.isNotEmpty
        ? _payProfileVersion
        : hourDocuments.isNotEmpty
        ? _hourEvidenceVersion
        : needsPayFlags ? _payFlagsVersion : _ordinaryVersion;
    final plain = utf8.encode(
      jsonEncode({
        'format': _payloadFormat,
        'version': version,
        'createdAt': (createdAt ?? DateTime.now()).toUtc().toIso8601String(),
        'events': [for (final item in items) _encodeItem(item)],
        if (hourDocuments.isNotEmpty)
          'hourDocuments': [for (final doc in hourDocuments) doc.toJson()],
        if (payProfiles.isNotEmpty) ...{
          'payProfiles': [for (final p in payProfiles) p.toJson()],
          'payAssignments': [for (final a in payAssignments) a.toJson()],
        },
        'workOvertimeAdjustments': [
          for (final adjustment in overtimeAdjustments)
            {
              'shiftItemId': adjustment.shiftItemId,
              'occurrenceDate': adjustment.occurrenceDate.toString(),
              'minutes': adjustment.minutes,
              'isCompleted': adjustment.isCompleted,
              'completedAt': adjustment.completedAt?.toUtc().toIso8601String(),
              'mealAllowanceReceived': adjustment.mealAllowanceReceived,
              if (adjustment.doubleDay) 'doubleDay': true,
              'actualWorkingTimes': adjustment.actualWorkingTimes,
              'flightAssignment': adjustment.flightAssignment,
              'supervisorName': adjustment.supervisorName,
              'submissionStatus': adjustment.submissionStatus.name,
              'notes': adjustment.notes,
            },
        ],
        'workFinishTimeCorrections': [
          for (final correction in finishTimeCorrections)
            {
              'id': correction.id,
              'shiftItemId': correction.shiftItemId,
              'occurrenceDate': correction.occurrenceDate.toString(),
              'previousCompletedAt': correction.previousCompletedAt
                  .toUtc()
                  .toIso8601String(),
              'correctedCompletedAt': correction.correctedCompletedAt
                  .toUtc()
                  .toIso8601String(),
              'correctedAt': correction.correctedAt.toUtc().toIso8601String(),
            },
        ],
        'workOccurrenceCoworkers': [
          for (final entry in occurrenceCoworkers)
            {
              'shiftItemId': entry.shiftItemId,
              'occurrenceDate': entry.occurrenceDate.toString(),
              'rosterCode': entry.rosterCode,
              'employerName': entry.employerName,
              'coworkers': entry.coworkers,
              if (entry.historical) 'historical': true,
              if (entry.historical || entry.associations.isNotEmpty) ...{
                'originalRosterCode': entry.originalRosterCode,
                'originalEmployerName': entry.originalEmployerName,
              },
              if (entry.associations.isNotEmpty)
                'associations': [
                  for (final row in entry.associations) row.toJson(),
                ],
            },
        ],
        'workSessions': [
          for (final session in workSessions) _encodeWorkSession(session),
        ],
        'academicTerms': [for (final term in academicTerms) _encodeTerm(term)],
        'workCodeLegends': [
          for (final entry in workCodeLegends)
            {
              'id': entry.id,
              'employer': entry.employer,
              'code': entry.code,
              'effectiveStartDate': entry.effectiveStartDate?.toString(),
              'effectiveEndDate': entry.effectiveEndDate?.toString(),
              'meaning': entry.assignmentDetails,
              'assignmentDetails': entry.assignmentDetails,
              'startMinute': entry.startMinute,
              'endMinute': entry.endMinute,
              'timeWindows': [
                for (final window in entry.timeWindows)
                  {
                    'startMinute': window.startMinute,
                    'endMinute': window.endMinute,
                    'endDayOffset': window.endDayOffset,
                  },
              ],
              'flightIds': entry.flightIds,
              if (entry.assignmentRole != null)
                'assignmentRole': entry.assignmentRole!.toJson(),
            },
        ],
        'supervisors': [
          for (final profile in supervisors)
            {
              'id': profile.id,
              'name': profile.name,
              'type': profile.type.name,
              'phone': profile.phone,
              'notes': profile.notes,
            },
        ],
      }),
    );
    if (plain.length > maxBytes) {
      throw const FormatException('This schedule is too large to back up.');
    }

    final random = Random.secure();
    final salt = List<int>.generate(_saltBytes, (_) => random.nextInt(256));
    final key = await _kdf.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );
    final box = await _cipher.encrypt(
      plain,
      secretKey: key,
      aad: utf8.encode(_aadFor(version)),
    );
    final bytes = utf8.encode(
      jsonEncode({
        'format': _format,
        'version': version,
        'cipher': 'AES-256-GCM',
        'kdf': 'PBKDF2-HMAC-SHA256',
        'iterations': _iterations,
        'salt': base64Encode(salt),
        'nonce': base64Encode(box.nonce),
        'mac': base64Encode(box.mac.bytes),
        'ciphertext': base64Encode(box.cipherText),
      }),
    );
    if (bytes.length > maxBytes) {
      throw const FormatException('This schedule is too large to back up.');
    }
    return Uint8List.fromList(bytes);
  }

  Future<ScheduleBackup> decode(
    List<int> bytes, {
    required String passphrase,
  }) async {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('This backup file is empty or too large.');
    }
    _validatePassphrase(passphrase);
    final envelope = _readObject(
      _decodeJson(bytes, 'Backup file is not valid.'),
      'Backup file is not valid.',
    );
    final version = envelope['version'];
    if (envelope['format'] != _format ||
        version is! int ||
        !_supportedVersions.contains(version)) {
      throw const FormatException('This backup format is not supported.');
    }
    if (envelope['cipher'] != 'AES-256-GCM' ||
        envelope['kdf'] != 'PBKDF2-HMAC-SHA256' ||
        envelope['iterations'] != _iterations) {
      throw const FormatException(
        'This backup uses unsupported security settings.',
      );
    }
    final salt = _base64Field(
      envelope,
      'salt',
      'Backup security data is invalid.',
    );
    final nonce = _base64Field(
      envelope,
      'nonce',
      'Backup security data is invalid.',
    );
    final mac = _base64Field(
      envelope,
      'mac',
      'Backup security data is invalid.',
    );
    final ciphertext = _base64Field(
      envelope,
      'ciphertext',
      'Backup security data is invalid.',
    );
    if (salt.length != _saltBytes ||
        nonce.length != _cipher.nonceLength ||
        mac.length != 16 ||
        ciphertext.isEmpty ||
        ciphertext.length > maxBytes) {
      throw const FormatException('Backup security data is invalid.');
    }
    final key = await _kdf.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );
    late final List<int> clear;
    try {
      clear = await _cipher.decrypt(
        SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
        aad: utf8.encode(_aadFor(version)),
      );
    } on Object {
      throw const FormatException(
        'This backup could not be unlocked. Check the passphrase and file.',
      );
    }
    final payload = _readObject(
      _decodeJson(clear, 'Backup contents are not valid.'),
      'Backup contents are not valid.',
    );
    if (payload['format'] != _payloadFormat ||
        payload['version'] != version ||
        payload['createdAt'] is! String ||
        payload['events'] is! List ||
        (payload['workOvertimeAdjustments'] != null &&
            payload['workOvertimeAdjustments'] is! List) ||
        (payload['workFinishTimeCorrections'] != null &&
            payload['workFinishTimeCorrections'] is! List) ||
        (payload['workCodeLegends'] != null &&
            payload['workCodeLegends'] is! List) ||
        (payload['academicTerms'] != null &&
            payload['academicTerms'] is! List) ||
        (payload['supervisors'] != null && payload['supervisors'] is! List) ||
        (payload['workOccurrenceCoworkers'] != null &&
            payload['workOccurrenceCoworkers'] is! List) ||
        (payload['workSessions'] != null && payload['workSessions'] is! List) ||
        (payload['importHistory'] != null &&
            payload['importHistory'] is! List) ||
        (payload['preferences'] != null && payload['preferences'] is! Map)) {
      throw const FormatException('Backup contents are not supported.');
    }
    if (payload['widgetProfiles'] != null &&
        payload['widgetProfiles'] is! List) {
      throw const FormatException('Backup widget setups are invalid.');
    }
    final createdAt = DateTime.tryParse(payload['createdAt']! as String);
    if (createdAt == null || !createdAt.isUtc) {
      throw const FormatException('Backup date is invalid.');
    }
    final rawItems = payload['events']! as List;
    final hourDocuments = <HourDocument>[];
    if (version == _hourEvidenceVersion ||
        (version >= _payProfileVersion && payload.containsKey('hourDocuments'))) {
      final raw = payload['hourDocuments'];
      if (raw is! List || raw.isEmpty || raw.length > maxItems) {
        throw const FormatException('Backup hour records are missing or invalid.');
      }
      for (final item in raw) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('A backup hour record is invalid.');
        }
        hourDocuments.add(HourDocument.fromJson(item));
      }
      HourEvidenceRepository.validateHistory(hourDocuments);
    } else if (payload.containsKey('hourDocuments')) {
      throw const FormatException('This backup version cannot contain hour records.');
    }
    final payProfiles = <PayProfile>[];
    final payAssignments = <PayAssignment>[];
    if (version == _payProfileVersion ||
        (version >= _associationVersion &&
            (payload.containsKey('payProfiles') ||
                payload.containsKey('payAssignments')))) {
      final profiles = payload['payProfiles'];
      final assignments = payload['payAssignments'];
      if (profiles is! List || profiles.isEmpty || profiles.length > maxItems ||
          assignments is! List || assignments.length > maxItems) {
        throw const FormatException('Backup pay history is missing or invalid.');
      }
      for (final value in profiles) {
        payProfiles.add(PayProfile.fromJson(
          _readObject(value, 'Invalid backup pay profile.'),
        ));
      }
      for (final value in assignments) {
        payAssignments.add(PayAssignment.fromJson(
          _readObject(value, 'Invalid backup pay assignment.'),
        ));
      }
      PayProfileRepository.validateHistory(payProfiles, payAssignments);
    } else if (payload.containsKey('payProfiles') ||
        payload.containsKey('payAssignments')) {
      throw const FormatException('This backup version cannot contain pay profiles.');
    }
    if (rawItems.length > maxItems) {
      throw const FormatException('This backup contains too many events.');
    }
    final items = <ScheduleItem>[];
    try {
      for (final raw in rawItems) {
        items.add(_decodeItem(_readObject(raw, 'Backup event is invalid.')));
      }
      _checkItems(items);
    } on FormatException {
      rethrow;
    } on Object {
      throw const FormatException(
        'A saved event in this backup is incomplete or invalid.',
      );
    }
    final terms = <AcademicTerm>[];
    final termIds = <String>{};
    final termNames = <String>{};
    final rawTerms = payload['academicTerms'] as List? ?? const [];
    if (rawTerms.length > maxItems) {
      throw const FormatException('This backup contains too many terms.');
    }
    for (final raw in rawTerms) {
      final term = _decodeTerm(_readObject(raw, 'Backup term is invalid.'));
      final naturalKey =
          '${term.institution.toLowerCase()}\u0000${term.name.toLowerCase()}';
      if (!termIds.add(term.id) || !termNames.add(naturalKey)) {
        throw const FormatException(
          'Backup academic terms contain duplicate entries.',
        );
      }
      terms.add(term);
    }
    _checkTermReferences(items, terms);
    final overtimeAdjustments = <WorkOvertimeAdjustment>[];
    final rawOvertime = payload['workOvertimeAdjustments'] as List? ?? const [];
    if (rawOvertime.length > maxItems) {
      throw const FormatException(
        'This backup contains too many overtime logs.',
      );
    }
    try {
      for (final raw in rawOvertime) {
        final value = _readObject(raw, 'Backup overtime entry is invalid.');
        final doubleDay = value['doubleDay'];
        if (value.containsKey('doubleDay') && doubleDay is! bool) {
          throw const FormatException('Invalid double day status.');
        }
        final mealReceived = value['mealAllowanceReceived'];
        if (mealReceived != null && mealReceived is! bool) {
          throw const FormatException('Invalid meal allowance status.');
        }
        final isCompleted = value['isCompleted'];
        if (isCompleted != null && isCompleted is! bool) {
          throw const FormatException(
            'Backup overtime completion status is invalid.',
          );
        }
        final completedAtValue = value['completedAt'];
        final completedAt = completedAtValue == null
            ? null
            : completedAtValue is String
            ? DateTime.tryParse(completedAtValue)
            : null;
        if (completedAtValue != null &&
            (completedAt == null || !completedAt.isUtc)) {
          throw const FormatException(
            'Backup shift completion time is invalid.',
          );
        }
        overtimeAdjustments.add(
          WorkOvertimeAdjustment(
            shiftItemId: _requiredString(value, 'shiftItemId', 256),
            occurrenceDate: _readDateValue(value['occurrenceDate']),
            minutes: _requiredInt(value, 'minutes'),
            isCompleted: isCompleted == true,
            completedAt: completedAt,
            mealAllowanceReceived: mealReceived == true,
            doubleDay: doubleDay == true,
            actualWorkingTimes: _optionalString(
              value,
              'actualWorkingTimes',
              512,
            ),
            flightAssignment: _optionalString(value, 'flightAssignment', 256),
            supervisorName: _optionalString(value, 'supervisorName', 256),
            submissionStatus: version >= 5
                ? _requiredEnum(
                    WorkOvertimeSubmissionStatus.values,
                    value['submissionStatus'],
                    'submissionStatus',
                  )
                : WorkOvertimeSubmissionStatus.draft,
            notes: _optionalString(value, 'notes', 2000),
          ),
        );
      }
      _checkOvertimeReferences(items, overtimeAdjustments);
    } on FormatException {
      rethrow;
    } on Object {
      throw const FormatException('Backup overtime entries are invalid.');
    }
    final finishTimeCorrections = <WorkFinishTimeCorrection>[];
    final rawFinishTimeCorrections =
        payload['workFinishTimeCorrections'] as List? ?? const [];
    if (rawFinishTimeCorrections.length > maxItems) {
      throw const FormatException(
        'This backup contains too many finish-time corrections.',
      );
    }
    try {
      for (final raw in rawFinishTimeCorrections) {
        final value = _readObject(
          raw,
          'Backup finish-time correction is invalid.',
        );
        finishTimeCorrections.add(
          WorkFinishTimeCorrection(
            id: _requiredString(value, 'id', 256),
            shiftItemId: _requiredString(value, 'shiftItemId', 256),
            occurrenceDate: _readDateValue(value['occurrenceDate']),
            previousCompletedAt: _requiredUtcDateTime(
              value,
              'previousCompletedAt',
            ),
            correctedCompletedAt: _requiredUtcDateTime(
              value,
              'correctedCompletedAt',
            ),
            correctedAt: _requiredUtcDateTime(value, 'correctedAt'),
          ),
        );
      }
      _checkFinishTimeCorrectionReferences(items, finishTimeCorrections);
    } on FormatException {
      rethrow;
    } on Object {
      throw const FormatException(
        'Backup finish-time corrections are invalid.',
      );
    }
    final occurrenceCoworkers = <WorkOccurrenceCoworkers>[];
    final rawOccurrenceCoworkers =
        payload['workOccurrenceCoworkers'] as List? ?? const [];
    if (rawOccurrenceCoworkers.length > maxItems) {
      throw const FormatException(
        'This backup contains too many shift coworker lists.',
      );
    }
    try {
      for (final raw in rawOccurrenceCoworkers) {
        final value = _readObject(raw, 'Backup shift coworkers are invalid.');
        final names = value['coworkers'];
        if (value.containsKey('historical') &&
            (version < _associationVersion || value['historical'] != true)) {
          throw const FormatException('Invalid historical coworker list.');
        }
        if (version < _associationVersion &&
            value.containsKey('associations')) {
          throw const FormatException('Unexpected backup worker assignments.');
        }
        if (value.containsKey('associations') &&
            (value['originalRosterCode'] is! String ||
                value['originalEmployerName'] is! String)) {
          throw const FormatException('Backup assignment scope is missing.');
        }
        if (names is! List || names.any((name) => name is! String)) {
          throw const FormatException('Backup shift coworkers are invalid.');
        }
        occurrenceCoworkers.add(
          WorkOccurrenceCoworkers(
            shiftItemId: _requiredString(value, 'shiftItemId', 256),
            occurrenceDate: _readDateValue(value['occurrenceDate']),
            rosterCode: _requiredString(value, 'rosterCode', 128),
            employerName: value['employerName'] as String?,
            coworkers: names.cast<String>(),
            historical: value['historical'] == true,
            originalRosterCode: value['originalRosterCode'] as String?,
            originalEmployerName: value['originalEmployerName'] as String?,
            associations: value.containsKey('associations')
                ? WorkOccurrenceCoworkers.readAssociations(
                    value['associations'],
                  )
                : const [],
          ),
        );
      }
      _checkOccurrenceCoworkerReferences(items, occurrenceCoworkers);
    } on FormatException {
      rethrow;
    } on Object {
      throw const FormatException('Backup shift coworkers are invalid.');
    }
    final workSessions = <WorkSession>[];
    final rawWorkSessions = payload['workSessions'] as List? ?? const [];
    if (rawWorkSessions.length > maxItems) {
      throw const FormatException(
        'This backup contains too many work sessions.',
      );
    }
    try {
      for (final raw in rawWorkSessions) {
        workSessions.add(
          _decodeWorkSession(
            _readObject(raw, 'Backup work session is invalid.'),
          ),
        );
      }
      _checkWorkSessionReferences(items, workSessions);
    } on FormatException {
      rethrow;
    } on Object {
      throw const FormatException('Backup work sessions are invalid.');
    }
    final legends = <WorkCodeLegend>[];
    final rawLegends = payload['workCodeLegends'] as List? ?? const [];
    if (rawLegends.length > maxItems) {
      throw const FormatException(
        'This backup contains too many roster codes.',
      );
    }
    final legendIds = <String>{};
    for (final raw in rawLegends) {
      final value = _readObject(raw, 'Backup roster code is invalid.');
      if (version < _associationVersion &&
          value.containsKey('assignmentRole')) {
        throw const FormatException('Unexpected roster role.');
      }
      final entry = WorkCodeLegend(
        id: _requiredString(value, 'id', 256),
        employer: (value['employer'] as String? ?? '').trim(),
        code: _requiredString(value, 'code', 128).trim(),
        assignmentDetails:
            (value['assignmentDetails'] as String? ??
                    value['meaning'] as String? ??
                    '')
                .trim(),
        startMinute: value['startMinute'] as int?,
        endMinute: value['endMinute'] as int?,
        timeWindows: _readTimeWindows(value['timeWindows']),
        flightIds: _readFlightIds(value['flightIds']),
        assignmentRole: value.containsKey('assignmentRole')
            ? AssignmentRole.fromJson(
                _readObject(value['assignmentRole'], 'Invalid roster role.'),
              )
            : null,
        effectiveStartDate: _optionalDate(value['effectiveStartDate']),
        effectiveEndDate: _optionalDate(value['effectiveEndDate']),
      );
      entry.validateAssignmentRole();
      final windows = entry.timeWindows;
      if (entry.employer.length > 512 ||
          entry.code.isEmpty ||
          entry.assignmentDetails.length > 4000 ||
          windows.length > 2 ||
          windows.any((window) => !window.isValid) ||
          !entry.hasValidLegacyTimeEndpoints ||
          (entry.effectiveStartDate != null &&
              entry.effectiveEndDate != null &&
              entry.effectiveStartDate!.compareTo(entry.effectiveEndDate!) >
                  0) ||
          !legendIds.add(entry.id)) {
        throw const FormatException(
          'Backup roster codes contain invalid or duplicate entries.',
        );
      }
      legends.add(entry);
    }
    if (version == _associationVersion &&
        !legends.any((e) => e.assignmentRole != null) &&
        !occurrenceCoworkers.any(
          (e) => e.historical || e.associations.isNotEmpty,
        )) {
      throw const FormatException(
        'Backup roster assignment details are missing.',
      );
    }
    final supervisors = <SupervisorProfile>[];
    final rawSupervisors = payload['supervisors'] as List? ?? const [];
    if (rawSupervisors.length > 1000) {
      throw const FormatException('This backup contains too many supervisors.');
    }
    final supervisorIds = <String>{};
    for (final raw in rawSupervisors) {
      final value = _readObject(raw, 'Backup supervisor is invalid.');
      final typeName = value['type'] as String? ?? 'permanent';
      final type = SupervisorType.values.where(
        (entry) => entry.name == typeName,
      );
      if (type.isEmpty) {
        throw const FormatException('Backup supervisor type is invalid.');
      }
      final profile = SupervisorProfile(
        id: _requiredString(value, 'id', 256),
        name: _requiredString(value, 'name', 256).trim(),
        type: type.first,
        phone: (value['phone'] as String? ?? '').trim(),
        notes: (value['notes'] as String? ?? '').trim(),
      );
      if (profile.name.isEmpty ||
          profile.phone.length > 128 ||
          profile.notes.length > 2000 ||
          !supervisorIds.add(profile.id)) {
        throw const FormatException(
          'Backup supervisor contacts contain invalid or duplicate entries.',
        );
      }
      supervisors.add(profile);
    }
    final preferences = <String, String>{};
    final rawPreferences = payload['preferences'] as Map? ?? const {};
    for (final entry in rawPreferences.entries) {
      if (entry.key is! String || entry.value is! String) {
        throw const FormatException('Backup preferences are invalid.');
      }
      preferences[entry.key as String] = entry.value as String;
    }
    _validatePreferences(preferences);
    final widgetProfiles = <WidgetConfigurationProfile>[];
    final rawWidgetProfiles = payload['widgetProfiles'] as List? ?? const [];
    if (rawWidgetProfiles.length > 1000) {
      throw const FormatException(
        'This backup contains too many widget setups.',
      );
    }
    for (final raw in rawWidgetProfiles) {
      final profile = WidgetConfigurationProfile.tryParse(raw);
      if (profile == null || widgetProfiles.contains(profile)) {
        throw const FormatException('Backup widget setups are invalid.');
      }
      widgetProfiles.add(profile);
    }
    _validateWidgetProfiles(widgetProfiles);
    final importHistory = <ScheduleImportHistoryEntry>[];
    final rawImportHistory = payload['importHistory'] as List? ?? const [];
    if (rawImportHistory.length >
        ScheduleImportHistoryRepository.retainedEntryLimit) {
      throw const FormatException(
        'This backup contains too much import history.',
      );
    }
    for (var index = 0; index < rawImportHistory.length; index++) {
      final value = _readObject(
        rawImportHistory[index],
        'Backup import history is invalid.',
      );
      final sourceName = value['sourceType'];
      final sourceType = sourceName is String
          ? ScheduleImportSourceType.values.where(
              (source) => source.name == sourceName,
            )
          : const <ScheduleImportSourceType>[];
      final importedAtValue = value['importedAt'];
      final importedAt = importedAtValue is String
          ? DateTime.tryParse(importedAtValue)
          : null;
      final parserVersion = value['parserVersion'];
      final proposed = value['proposedCount'];
      final accepted = value['acceptedCount'];
      final rejected = value['rejectedCount'];
      final skipped = value['skippedCount'];
      final warnings = value['warningsCount'];
      if (sourceType.isEmpty ||
          importedAt == null ||
          !importedAt.isUtc ||
          parserVersion is! String ||
          parserVersion.trim().isEmpty ||
          parserVersion.length > 32 ||
          proposed is! int ||
          accepted is! int ||
          rejected is! int ||
          skipped is! int ||
          warnings is! int ||
          [
            proposed,
            accepted,
            rejected,
            skipped,
            warnings,
          ].any((count) => count < 0) ||
          accepted + rejected + skipped != proposed) {
        throw const FormatException('Backup import history is invalid.');
      }
      importHistory.add(
        ScheduleImportHistoryEntry(
          id: index + 1,
          sourceType: sourceType.first,
          importedAt: importedAt,
          parserVersion: parserVersion,
          proposedCount: proposed,
          acceptedCount: accepted,
          rejectedCount: rejected,
          skippedCount: skipped,
          warningsCount: warnings,
        ),
      );
    }
    _validateImportHistory(importHistory);
    return ScheduleBackup(
      createdAt: createdAt,
      items: items,
      workCodeLegends: legends,
      academicTerms: terms,
      supervisors: supervisors,
      overtimeAdjustments: overtimeAdjustments,
      finishTimeCorrections: finishTimeCorrections,
      occurrenceCoworkers: occurrenceCoworkers,
      workSessions: workSessions,
      hourDocuments: hourDocuments,
      payProfiles: payProfiles,
      payAssignments: payAssignments,
      importHistory: importHistory,
      preferences: preferences,
      widgetProfiles: widgetProfiles,
    );
  }

  static void _validatePreferences(Map<String, String> preferences) {
    if (preferences.length > 1000 ||
        preferences.entries.any(
          (entry) =>
              entry.key.trim().isEmpty ||
              entry.key.length > 256 ||
              entry.value.length > 100000,
        )) {
      throw const FormatException('Backup preferences are invalid.');
    }
  }

  static void _validateWidgetProfiles(
    List<WidgetConfigurationProfile> profiles,
  ) {
    if (profiles.length > 1000 || profiles.toSet().length != profiles.length) {
      throw const FormatException('Backup widget setups are invalid.');
    }
    if (profiles.any(
      (profile) =>
          WidgetConfigurationProfile.tryParse(profile.toJson()) == null,
    )) {
      throw const FormatException('Backup widget setups are invalid.');
    }
  }

  static void _validateImportHistory(List<ScheduleImportHistoryEntry> entries) {
    if (entries.length > ScheduleImportHistoryRepository.retainedEntryLimit ||
        entries.any((entry) {
          final parserVersion = entry.parserVersion.trim();
          return !entry.importedAt.isUtc ||
              parserVersion.isEmpty ||
              parserVersion.length > 32 ||
              entry.proposedCount < 0 ||
              entry.acceptedCount < 0 ||
              entry.rejectedCount < 0 ||
              entry.skippedCount < 0 ||
              entry.warningsCount < 0 ||
              entry.acceptedCount + entry.rejectedCount + entry.skippedCount !=
                  entry.proposedCount;
        })) {
      throw const FormatException('Backup import history is invalid.');
    }
  }

  static final _cipher = AesGcm.with256bits();
  static final _kdf = Pbkdf2.hmacSha256(iterations: _iterations, bits: 256);

  static void _validatePassphrase(String value) {
    if (value.trim().length < 12 || value.length > 256) {
      throw const FormatException(
        'Use a passphrase between 12 and 256 characters.',
      );
    }
  }

  static void _checkItems(List<ScheduleItem> items) {
    final ids = <String>{};
    for (final item in items) {
      if (item.id.length > 256 ||
          item.title.length > _maxShiftText ||
          (item.code?.length ?? 0) > _maxShiftText) {
        throw const FormatException(
          'An event ID, title or code exceeds the backup limit.',
        );
      }
      if (!ids.add(item.id)) {
        throw const FormatException('The backup contains duplicate event IDs.');
      }
    }
  }

  static void _checkOvertimeReferences(
    List<ScheduleItem> items,
    List<WorkOvertimeAdjustment> adjustments,
  ) {
    if (adjustments.length > maxItems) {
      throw const FormatException(
        'This schedule contains too many overtime logs.',
      );
    }
    final byId = {for (final item in items) item.id: item};
    final seen = <String>{};
    for (final adjustment in adjustments) {
      final shift = byId[adjustment.shiftItemId];
      final recurrence = shift?.recurrence;
      final validOccurrence =
          shift != null &&
          (recurrence == null
              ? adjustment.occurrenceDate == shift.startDate
              : adjustment.occurrenceDate.compareTo(shift.startDate) >= 0 &&
                    (recurrence.until == null ||
                        adjustment.occurrenceDate.compareTo(
                              recurrence.until!,
                            ) <=
                            0) &&
                    recurrence.weekdays.contains(
                      adjustment.occurrenceDate.weekday,
                    ) &&
                    !recurrence.exceptionDates.contains(
                      adjustment.occurrenceDate,
                    ));
      final key = '${adjustment.shiftItemId}|${adjustment.occurrenceDate}';
      if (!validOccurrence ||
          shift.kind != ScheduleKind.work ||
          (shift.workCategory != WorkCategory.shift &&
              shift.workCategory != WorkCategory.callOut) ||
          shift.hasNoTime ||
          shift.intervals.isEmpty ||
          !seen.add(key)) {
        throw const FormatException('Backup overtime entries are invalid.');
      }
    }
  }

  static void _checkFinishTimeCorrectionReferences(
    List<ScheduleItem> items,
    List<WorkFinishTimeCorrection> corrections,
  ) {
    if (corrections.length > maxItems) {
      throw const FormatException(
        'This backup contains too many finish-time corrections.',
      );
    }
    final byId = {for (final item in items) item.id: item};
    final seen = <String>{};
    for (final correction in corrections) {
      final shift = byId[correction.shiftItemId];
      final recurrence = shift?.recurrence;
      final validOccurrence =
          shift != null &&
          (recurrence == null
              ? correction.occurrenceDate == shift.startDate
              : correction.occurrenceDate.compareTo(shift.startDate) >= 0 &&
                    (recurrence.until == null ||
                        correction.occurrenceDate.compareTo(
                              recurrence.until!,
                            ) <=
                            0) &&
                    recurrence.weekdays.contains(
                      correction.occurrenceDate.weekday,
                    ) &&
                    !recurrence.exceptionDates.contains(
                      correction.occurrenceDate,
                    ));
      final key = correction.id;
      if (!validOccurrence ||
          shift.kind != ScheduleKind.work ||
          (shift.workCategory != WorkCategory.shift &&
              shift.workCategory != WorkCategory.callOut) ||
          shift.hasNoTime ||
          shift.intervals.isEmpty ||
          correction.id.trim().isEmpty ||
          correction.id.length > 256 ||
          correction.shiftItemId.trim().isEmpty ||
          !correction.previousCompletedAt.isUtc ||
          !correction.correctedCompletedAt.isUtc ||
          !correction.correctedAt.isUtc ||
          correction.previousCompletedAt == correction.correctedCompletedAt ||
          !seen.add(key)) {
        throw const FormatException(
          'Backup finish-time corrections are invalid.',
        );
      }
    }
  }

  static DateTime _requiredUtcDateTime(Map<String, Object?> value, String key) {
    final raw = value[key];
    final parsed = raw is String ? DateTime.tryParse(raw) : null;
    if (parsed == null || !parsed.isUtc) {
      throw const FormatException(
        'Backup finish-time correction timestamps are invalid.',
      );
    }
    return parsed;
  }

  static void _checkOccurrenceCoworkerReferences(
    List<ScheduleItem> items,
    List<WorkOccurrenceCoworkers> assignments,
  ) {
    if (assignments.length > maxItems) {
      throw const FormatException(
        'This schedule contains too many shift coworker lists.',
      );
    }
    final byId = {for (final item in items) item.id: item};
    final seen = <String>{};
    for (final assignment in assignments) {
      final shift = byId[assignment.shiftItemId];
      final key = '${assignment.shiftItemId}|${assignment.occurrenceDate}';
      if (shift == null ||
          (!assignment.historical && !assignment.belongsTo(shift)) ||
          !seen.add(key)) {
        throw const FormatException('Backup shift coworkers are invalid.');
      }
    }
  }

  static void _checkWorkSessionReferences(
    List<ScheduleItem> items,
    List<WorkSession> sessions,
  ) {
    if (sessions.length > maxItems) {
      throw const FormatException(
        'This backup contains too many work sessions.',
      );
    }
    final byId = {for (final item in items) item.id: item};
    final ids = <String>{};
    final scheduledKeys = <String>{};
    var hasActiveSession = false;
    for (final session in sessions) {
      if (session.isActive) {
        if (hasActiveSession) {
          throw const FormatException(
            'A backup cannot restore more than one active work session.',
          );
        }
        hasActiveSession = true;
      }
      if (session.title.length > _maxShiftText ||
          (session.code?.length ?? 0) > _maxShiftText) {
        throw const FormatException(
          'A work session title or code exceeds the backup limit.',
        );
      }
      if (!ids.add(session.id) || session.id.length > 256) {
        throw const FormatException(
          'Backup work session identities are invalid.',
        );
      }
      if (session.category != WorkCategory.shift &&
          session.category != WorkCategory.callOut) {
        throw const FormatException('Backup work session category is invalid.');
      }
      final linkedId = session.scheduleItemId;
      if (linkedId == null) continue;
      final item = byId[linkedId];
      final recurrence = item?.recurrence;
      final date = session.occurrenceDate;
      final validOccurrence =
          item != null &&
          (recurrence == null
              ? date == item.startDate
              : date.compareTo(item.startDate) >= 0 &&
                    (recurrence.until == null ||
                        date.compareTo(recurrence.until!) <= 0) &&
                    recurrence.weekdays.contains(date.weekday) &&
                    !recurrence.exceptionDates.contains(date));
      final key = '$linkedId|$date';
      if (!validOccurrence ||
          item.kind != ScheduleKind.work ||
          item.workCategory != session.category ||
          item.hasNoTime ||
          !scheduledKeys.add(key)) {
        throw const FormatException('Backup work session links are invalid.');
      }
    }
  }

  static Map<String, Object?> _encodeWorkSession(WorkSession session) => {
    'id': session.id,
    'scheduleItemId': session.scheduleItemId,
    'occurrenceDate': session.occurrenceDate.toString(),
    'title': session.title,
    'category': session.category.name,
    'employerName': session.employerName,
    'code': session.code,
    'timeZoneId': session.timeZoneId,
    'supervisorName': session.supervisorName,
    'coworkers': session.coworkers,
    'intervals': [
      for (final interval in session.intervals)
        {
          'startedAt': interval.startedAt.toIso8601String(),
          'endedAt': interval.endedAt?.toIso8601String(),
          'endReason': interval.endReason?.name,
        },
    ],
    'completedAt': session.completedAt?.toIso8601String(),
  };

  static WorkSession _decodeWorkSession(Map<String, Object?> json) {
    final rawIntervals = _requiredList(json, 'intervals', 100);
    final intervals = <WorkSessionInterval>[];
    for (final raw in rawIntervals) {
      final value = _readObject(raw, 'Backup work interval is invalid.');
      intervals.add(
        WorkSessionInterval(
          startedAt: _requiredUtcDateTime(value, 'startedAt'),
          endedAt: value['endedAt'] == null
              ? null
              : _requiredUtcDateTime(value, 'endedAt'),
          endReason: value['endReason'] == null
              ? null
              : _requiredEnum(
                  WorkSessionIntervalEndReason.values,
                  value['endReason'],
                  'endReason',
                ),
        ),
      );
    }
    final completedAt = json['completedAt'] == null
        ? null
        : _requiredUtcDateTime(json, 'completedAt');
    return WorkSession(
      id: _requiredString(json, 'id', 256),
      scheduleItemId: _optionalString(json, 'scheduleItemId', 256),
      occurrenceDate: _readDateValue(json['occurrenceDate']),
      title: _requiredString(json, 'title', _maxShiftText),
      category: _requiredEnum(
        WorkCategory.values,
        json['category'],
        'category',
      ),
      employerName: _optionalString(json, 'employerName', 512),
      code: _optionalString(json, 'code', _maxShiftText),
      timeZoneId: _optionalString(json, 'timeZoneId', 256),
      supervisorName: _optionalString(json, 'supervisorName', 512),
      coworkers: _readCoworkers(json['coworkers']),
      intervals: intervals,
      completedAt: completedAt,
    );
  }

  static void _checkTermReferences(
    List<ScheduleItem> items,
    List<AcademicTerm> terms,
  ) {
    final termIds = terms.map((term) => term.id).toSet();
    if (items.any(
      (item) =>
          item.academicTermId != null && !termIds.contains(item.academicTermId),
    )) {
      throw const FormatException(
        'A study event refers to an academic term missing from this backup.',
      );
    }
  }

  static Map<String, Object?> _encodeTerm(AcademicTerm term) => {
    'id': term.id,
    'institution': term.institution,
    'name': term.name,
    'startDate': term.startDate.toString(),
    'endDate': term.endDate.toString(),
  };

  static AcademicTerm _decodeTerm(Map<String, Object?> json) => AcademicTerm(
    id: _requiredString(json, 'id', 256),
    institution: _requiredString(json, 'institution', 512),
    name: _requiredString(json, 'name', 256),
    startDate: _readDateValue(json['startDate']),
    endDate: _readDateValue(json['endDate']),
  );

  static Map<String, Object?> _encodeItem(ScheduleItem item) => {
    'id': item.id,
    'kind': item.kind.name,
    'title': item.title,
    'startDate': item.startDate.toString(),
    'timeZoneId': item.timeZoneId,
    'code': item.code,
    'academicTermId': item.academicTermId,
    'employerName': item.employerName,
    'departmentName': item.departmentName,
    'jobRole': item.jobRole,
    'codeMeaning': item.codeMeaning,
    'coworkers': item.coworkers,
    'location': item.location,
    'notes': item.notes,
    'reportingInstruction': item.reportingInstruction,
    'supervisorName': item.supervisorName,
    'supervisorPhone': item.supervisorPhone,
    'contactName': item.contactName,
    'contactPhone': item.contactPhone,
    'intervals': [
      for (final interval in item.intervals) _encodeInterval(interval),
    ],
    'actualIntervals': item.actualIntervals == null
        ? null
        : [
            for (final interval in item.actualIntervals!)
              _encodeInterval(interval),
          ],
    'recurrence': item.recurrence == null
        ? null
        : {
            'weekdays': item.recurrence!.weekdays.toList()..sort(),
            'until': item.recurrence!.until?.toString(),
            'exceptionDates':
                item.recurrence!.exceptionDates
                    .map((date) => date.toString())
                    .toList()
                  ..sort(),
          },
    'workCategory': item.workCategory?.name,
    'deadlineType': item.deadlineType?.name,
    'isCompleted': item.isCompleted,
    'allDay': item.allDay,
    'reminderMinutesBefore': item.reminderMinutesBefore,
    'importProvenance': item.importProvenance == null
        ? null
        : {
            'format': item.importProvenance!.format,
            'uid': item.importProvenance!.uid,
            'sourceName': item.importProvenance!.sourceName,
            'sourceText': item.importProvenance!.sourceText,
            'importedAt': item.importProvenance!.importedAt
                .toUtc()
                .toIso8601String(),
          },
  };

  static ScheduleItem _decodeItem(Map<String, Object?> json) {
    List<EventInterval> decodeIntervals(String key) =>
        _requiredList(json, key, 32)
            .map((raw) {
              final interval = _readObject(raw, 'Backup interval is invalid.');
              return EventInterval(
                startDayOffset: _requiredInt(interval, 'startDayOffset'),
                startMinute: _requiredInt(interval, 'startMinute'),
                endDayOffset: _requiredInt(interval, 'endDayOffset'),
                endMinute: _requiredInt(interval, 'endMinute'),
                startFoldChoice: _optionalEnum(
                  CivilTimeFoldChoice.values,
                  interval['startFoldChoice'],
                ),
                endFoldChoice: _optionalEnum(
                  CivilTimeFoldChoice.values,
                  interval['endFoldChoice'],
                ),
              );
            })
            .toList(growable: false);
    final intervals = decodeIntervals('intervals');
    final actualIntervals = json['actualIntervals'] == null
        ? null
        : decodeIntervals('actualIntervals');
    final recurrenceJson = json['recurrence'];
    WeeklyRecurrence? recurrence;
    if (recurrenceJson != null) {
      final value = _readObject(
        recurrenceJson,
        'Backup recurrence is invalid.',
      );
      final weekdays = _requiredList(
        value,
        'weekdays',
        7,
      ).map((day) => day is int ? day : -1).toSet();
      final until = _optionalDate(value['until']);
      final exceptions = _requiredList(
        value,
        'exceptionDates',
        10000,
      ).map(_readDateValue).toSet();
      recurrence = WeeklyRecurrence(
        weekdays: weekdays,
        until: until,
        exceptionDates: exceptions,
      );
    }
    final kind = _requiredEnum(ScheduleKind.values, json['kind'], 'kind');
    final allDay = json['allDay'];
    if (allDay != null && allDay is! bool) {
      throw const FormatException('Backup all-day value is invalid.');
    }
    final reminderMinutesBefore = json['reminderMinutesBefore'];
    if (reminderMinutesBefore != null && reminderMinutesBefore is! int) {
      throw const FormatException('Backup reminder is invalid.');
    }
    final workCategory = _optionalEnum(
      WorkCategory.values,
      json['workCategory'],
    );
    final deadlineType = _optionalEnum(
      DeadlineType.values,
      json['deadlineType'],
    );
    if (kind == ScheduleKind.work && workCategory == null) {
      throw const FormatException('Backup work category is missing.');
    }
    if (kind == ScheduleKind.deadline && deadlineType == null) {
      throw const FormatException('Backup deadline type is missing.');
    }
    final isCompleted = json['isCompleted'];
    if (isCompleted != null && isCompleted is! bool) {
      throw const FormatException('Backup completion status is invalid.');
    }
    final completionSupported =
        kind == ScheduleKind.deadline ||
        (kind == ScheduleKind.work &&
            (workCategory == WorkCategory.shift ||
                workCategory == WorkCategory.overtime ||
                workCategory == WorkCategory.training ||
                workCategory == WorkCategory.callOut));
    if (isCompleted == true && !completionSupported) {
      throw const FormatException(
        'This event type does not support completion tracking.',
      );
    }
    if (actualIntervals != null && isCompleted != true) {
      throw const FormatException(
        'Actual work times require a completed shift or training session.',
      );
    }
    final provenanceJson = json['importProvenance'];
    ScheduleImportProvenance? provenance;
    if (provenanceJson != null) {
      final value = _readObject(
        provenanceJson,
        'Backup import provenance is invalid.',
      );
      final importedAt = DateTime.tryParse(
        _requiredString(value, 'importedAt', 64),
      );
      if (importedAt == null || !importedAt.isUtc) {
        throw const FormatException('Backup import date is invalid.');
      }
      provenance = ScheduleImportProvenance(
        format: _requiredString(value, 'format', 64),
        uid: _requiredString(value, 'uid', 1024),
        sourceName: _requiredString(value, 'sourceName', 512),
        sourceText: _requiredString(value, 'sourceText', maxBytes),
        importedAt: importedAt,
      );
    }
    return ScheduleItem(
      id: _requiredString(json, 'id', 256),
      kind: kind,
      title: _requiredString(json, 'title', _maxShiftText),
      startDate: _readDateValue(json['startDate']),
      timeZoneId: _optionalString(json, 'timeZoneId', 128),
      code: _optionalString(json, 'code', _maxShiftText),
      academicTermId: _optionalString(json, 'academicTermId', 256),
      employerName: _optionalString(json, 'employerName', 512),
      departmentName: _optionalString(json, 'departmentName', 512),
      jobRole: _optionalString(json, 'jobRole', 512),
      codeMeaning: _optionalString(json, 'codeMeaning', 16384),
      coworkers: _readCoworkers(json['coworkers']),
      location: _optionalString(json, 'location', 16384),
      notes: _optionalString(json, 'notes', 16384),
      reportingInstruction: _optionalString(
        json,
        'reportingInstruction',
        16384,
      ),
      supervisorName: _optionalString(json, 'supervisorName', 512),
      supervisorPhone: _optionalString(json, 'supervisorPhone', 256),
      contactName: _optionalString(json, 'contactName', 512),
      contactPhone: _optionalString(json, 'contactPhone', 256),
      intervals: intervals,
      recurrence: recurrence,
      workCategory: workCategory,
      deadlineType: deadlineType,
      isCompleted: isCompleted == true,
      actualIntervals: actualIntervals,
      allDay: allDay == true,
      reminderMinutesBefore: reminderMinutesBefore as int?,
      importProvenance: provenance,
    );
  }

  static Map<String, Object?> _encodeInterval(EventInterval interval) => {
    'startDayOffset': interval.startDayOffset,
    'startMinute': interval.startMinute,
    'endDayOffset': interval.endDayOffset,
    'endMinute': interval.endMinute,
    'startFoldChoice': interval.startFoldChoice?.name,
    'endFoldChoice': interval.endFoldChoice?.name,
  };

  static Object? _decodeJson(List<int> bytes, String error) {
    try {
      return jsonDecode(utf8.decode(bytes, allowMalformed: false));
    } on Object {
      throw FormatException(error);
    }
  }

  static Map<String, Object?> _readObject(Object? value, String error) {
    if (value is! Map || value.keys.any((key) => key is! String)) {
      throw FormatException(error);
    }
    return value.cast<String, Object?>();
  }

  static List<Object?> _requiredList(
    Map<String, Object?> json,
    String key,
    int maxLength,
  ) {
    final value = json[key];
    if (value is! List || value.length > maxLength) {
      throw FormatException('Backup $key list is invalid.');
    }
    return value.cast<Object?>();
  }

  static int _requiredInt(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is! int) throw FormatException('Backup $key is invalid.');
    return value;
  }

  static String _requiredString(
    Map<String, Object?> json,
    String key,
    int maxLength,
  ) {
    final value = json[key];
    if (value is! String || value.isEmpty || value.length > maxLength) {
      throw FormatException('Backup $key is invalid.');
    }
    return value;
  }

  static List<String> _readFlightIds(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List ||
        raw.length > 100 ||
        raw.any((value) => value is! String)) {
      throw const FormatException('Backup flight references are invalid.');
    }
    final result = <String>[];
    final seen = <String>{};
    for (final value in raw.cast<String>()) {
      final id = value.trim();
      if (id.isEmpty || id.length > 32 || !seen.add(id.toUpperCase())) {
        throw const FormatException('Backup flight references are invalid.');
      }
      result.add(id);
    }
    return result;
  }

  static List<String> _readCoworkers(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List ||
        raw.length > 100 ||
        raw.any((value) => value is! String || value.length > 512)) {
      throw const FormatException('Backup coworker names are invalid.');
    }
    return raw.cast<String>();
  }

  static List<WorkCodeTimeWindow> _readTimeWindows(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List || raw.length > 2) {
      throw const FormatException('Backup shift-code times are invalid.');
    }
    return [for (final value in raw) _readTimeWindow(value)];
  }

  static WorkCodeTimeWindow _readTimeWindow(Object? raw) {
    final value = _readObject(raw, 'Backup shift-code time is invalid.');
    final startMinute = value['startMinute'];
    final endMinute = value['endMinute'];
    final endDayOffset = value['endDayOffset'] ?? 0;
    if (startMinute is! int || endMinute is! int || endDayOffset is! int) {
      throw const FormatException('Backup shift-code time is invalid.');
    }
    final window = WorkCodeTimeWindow(
      startMinute: startMinute,
      endMinute: endMinute,
      endDayOffset: endDayOffset,
    );
    if (!window.isValid) {
      throw const FormatException('Backup shift-code time is invalid.');
    }
    return window;
  }

  static String? _optionalString(
    Map<String, Object?> json,
    String key,
    int maxLength,
  ) {
    final value = json[key];
    if (value == null) return null;
    if (value is! String || value.length > maxLength) {
      throw FormatException('Backup $key is invalid.');
    }
    return value;
  }

  static T _requiredEnum<T extends Enum>(
    List<T> values,
    Object? raw,
    String key,
  ) {
    if (raw is! String) throw FormatException('Backup $key is invalid.');
    for (final value in values) {
      if (value.name == raw) return value;
    }
    throw FormatException('Backup $key is not supported.');
  }

  static T? _optionalEnum<T extends Enum>(List<T> values, Object? raw) {
    if (raw == null) return null;
    if (raw is! String) {
      throw const FormatException('Backup category is invalid.');
    }
    for (final value in values) {
      if (value.name == raw) return value;
    }
    throw const FormatException('Backup category is not supported.');
  }

  static CivilDate _readDateValue(Object? raw) {
    if (raw is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      throw const FormatException('Backup date is invalid.');
    }
    final parts = raw.split('-').map(int.parse).toList();
    final date = CivilDate(parts[0], parts[1], parts[2]);
    if (!date.isValid) throw const FormatException('Backup date is invalid.');
    return date;
  }

  static CivilDate? _optionalDate(Object? raw) =>
      raw == null ? null : _readDateValue(raw);

  static List<int> _base64Field(
    Map<String, Object?> json,
    String key,
    String error,
  ) {
    final value = json[key];
    if (value is! String) throw FormatException(error);
    try {
      return base64Decode(value);
    } on Object {
      throw FormatException(error);
    }
  }
}
