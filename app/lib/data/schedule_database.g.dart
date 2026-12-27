// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'schedule_database.dart';

// ignore_for_file: type=lint
class $AcademicTermRowsTable extends AcademicTermRows
    with TableInfo<$AcademicTermRowsTable, AcademicTermRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AcademicTermRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _institutionMeta = const VerificationMeta(
    'institution',
  );
  @override
  late final GeneratedColumn<String> institution = GeneratedColumn<String>(
    'institution',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startDateMeta = const VerificationMeta(
    'startDate',
  );
  @override
  late final GeneratedColumn<String> startDate = GeneratedColumn<String>(
    'start_date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _endDateMeta = const VerificationMeta(
    'endDate',
  );
  @override
  late final GeneratedColumn<String> endDate = GeneratedColumn<String>(
    'end_date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    institution,
    name,
    startDate,
    endDate,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'academic_term_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<AcademicTermRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('institution')) {
      context.handle(
        _institutionMeta,
        institution.isAcceptableOrUnknown(
          data['institution']!,
          _institutionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_institutionMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('start_date')) {
      context.handle(
        _startDateMeta,
        startDate.isAcceptableOrUnknown(data['start_date']!, _startDateMeta),
      );
    } else if (isInserting) {
      context.missing(_startDateMeta);
    }
    if (data.containsKey('end_date')) {
      context.handle(
        _endDateMeta,
        endDate.isAcceptableOrUnknown(data['end_date']!, _endDateMeta),
      );
    } else if (isInserting) {
      context.missing(_endDateMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AcademicTermRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AcademicTermRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      institution: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}institution'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      startDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}start_date'],
      )!,
      endDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}end_date'],
      )!,
    );
  }

  @override
  $AcademicTermRowsTable createAlias(String alias) {
    return $AcademicTermRowsTable(attachedDatabase, alias);
  }
}

class AcademicTermRow extends DataClass implements Insertable<AcademicTermRow> {
  final String id;
  final String institution;
  final String name;
  final String startDate;
  final String endDate;
  const AcademicTermRow({
    required this.id,
    required this.institution,
    required this.name,
    required this.startDate,
    required this.endDate,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['institution'] = Variable<String>(institution);
    map['name'] = Variable<String>(name);
    map['start_date'] = Variable<String>(startDate);
    map['end_date'] = Variable<String>(endDate);
    return map;
  }

  AcademicTermRowsCompanion toCompanion(bool nullToAbsent) {
    return AcademicTermRowsCompanion(
      id: Value(id),
      institution: Value(institution),
      name: Value(name),
      startDate: Value(startDate),
      endDate: Value(endDate),
    );
  }

  factory AcademicTermRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AcademicTermRow(
      id: serializer.fromJson<String>(json['id']),
      institution: serializer.fromJson<String>(json['institution']),
      name: serializer.fromJson<String>(json['name']),
      startDate: serializer.fromJson<String>(json['startDate']),
      endDate: serializer.fromJson<String>(json['endDate']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'institution': serializer.toJson<String>(institution),
      'name': serializer.toJson<String>(name),
      'startDate': serializer.toJson<String>(startDate),
      'endDate': serializer.toJson<String>(endDate),
    };
  }

  AcademicTermRow copyWith({
    String? id,
    String? institution,
    String? name,
    String? startDate,
    String? endDate,
  }) => AcademicTermRow(
    id: id ?? this.id,
    institution: institution ?? this.institution,
    name: name ?? this.name,
    startDate: startDate ?? this.startDate,
    endDate: endDate ?? this.endDate,
  );
  AcademicTermRow copyWithCompanion(AcademicTermRowsCompanion data) {
    return AcademicTermRow(
      id: data.id.present ? data.id.value : this.id,
      institution: data.institution.present
          ? data.institution.value
          : this.institution,
      name: data.name.present ? data.name.value : this.name,
      startDate: data.startDate.present ? data.startDate.value : this.startDate,
      endDate: data.endDate.present ? data.endDate.value : this.endDate,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AcademicTermRow(')
          ..write('id: $id, ')
          ..write('institution: $institution, ')
          ..write('name: $name, ')
          ..write('startDate: $startDate, ')
          ..write('endDate: $endDate')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, institution, name, startDate, endDate);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AcademicTermRow &&
          other.id == this.id &&
          other.institution == this.institution &&
          other.name == this.name &&
          other.startDate == this.startDate &&
          other.endDate == this.endDate);
}

class AcademicTermRowsCompanion extends UpdateCompanion<AcademicTermRow> {
  final Value<String> id;
  final Value<String> institution;
  final Value<String> name;
  final Value<String> startDate;
  final Value<String> endDate;
  final Value<int> rowid;
  const AcademicTermRowsCompanion({
    this.id = const Value.absent(),
    this.institution = const Value.absent(),
    this.name = const Value.absent(),
    this.startDate = const Value.absent(),
    this.endDate = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AcademicTermRowsCompanion.insert({
    required String id,
    required String institution,
    required String name,
    required String startDate,
    required String endDate,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       institution = Value(institution),
       name = Value(name),
       startDate = Value(startDate),
       endDate = Value(endDate);
  static Insertable<AcademicTermRow> custom({
    Expression<String>? id,
    Expression<String>? institution,
    Expression<String>? name,
    Expression<String>? startDate,
    Expression<String>? endDate,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (institution != null) 'institution': institution,
      if (name != null) 'name': name,
      if (startDate != null) 'start_date': startDate,
      if (endDate != null) 'end_date': endDate,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AcademicTermRowsCompanion copyWith({
    Value<String>? id,
    Value<String>? institution,
    Value<String>? name,
    Value<String>? startDate,
    Value<String>? endDate,
    Value<int>? rowid,
  }) {
    return AcademicTermRowsCompanion(
      id: id ?? this.id,
      institution: institution ?? this.institution,
      name: name ?? this.name,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (institution.present) {
      map['institution'] = Variable<String>(institution.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (startDate.present) {
      map['start_date'] = Variable<String>(startDate.value);
    }
    if (endDate.present) {
      map['end_date'] = Variable<String>(endDate.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AcademicTermRowsCompanion(')
          ..write('id: $id, ')
          ..write('institution: $institution, ')
          ..write('name: $name, ')
          ..write('startDate: $startDate, ')
          ..write('endDate: $endDate, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ScheduleRowsTable extends ScheduleRows
    with TableInfo<$ScheduleRowsTable, ScheduleRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ScheduleRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<int> kind = GeneratedColumn<int>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startDateMeta = const VerificationMeta(
    'startDate',
  );
  @override
  late final GeneratedColumn<String> startDate = GeneratedColumn<String>(
    'start_date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _timeZoneIdMeta = const VerificationMeta(
    'timeZoneId',
  );
  @override
  late final GeneratedColumn<String> timeZoneId = GeneratedColumn<String>(
    'time_zone_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _codeMeta = const VerificationMeta('code');
  @override
  late final GeneratedColumn<String> code = GeneratedColumn<String>(
    'code',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _codeMeaningMeta = const VerificationMeta(
    'codeMeaning',
  );
  @override
  late final GeneratedColumn<String> codeMeaning = GeneratedColumn<String>(
    'code_meaning',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _employerNameMeta = const VerificationMeta(
    'employerName',
  );
  @override
  late final GeneratedColumn<String> employerName = GeneratedColumn<String>(
    'employer_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _departmentNameMeta = const VerificationMeta(
    'departmentName',
  );
  @override
  late final GeneratedColumn<String> departmentName = GeneratedColumn<String>(
    'department_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _jobRoleMeta = const VerificationMeta(
    'jobRole',
  );
  @override
  late final GeneratedColumn<String> jobRole = GeneratedColumn<String>(
    'job_role',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _locationMeta = const VerificationMeta(
    'location',
  );
  @override
  late final GeneratedColumn<String> location = GeneratedColumn<String>(
    'location',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _notesMeta = const VerificationMeta('notes');
  @override
  late final GeneratedColumn<String> notes = GeneratedColumn<String>(
    'notes',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _reportingInstructionMeta =
      const VerificationMeta('reportingInstruction');
  @override
  late final GeneratedColumn<String> reportingInstruction =
      GeneratedColumn<String>(
        'reporting_instruction',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _supervisorNameMeta = const VerificationMeta(
    'supervisorName',
  );
  @override
  late final GeneratedColumn<String> supervisorName = GeneratedColumn<String>(
    'supervisor_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _supervisorPhoneMeta = const VerificationMeta(
    'supervisorPhone',
  );
  @override
  late final GeneratedColumn<String> supervisorPhone = GeneratedColumn<String>(
    'supervisor_phone',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _contactNameMeta = const VerificationMeta(
    'contactName',
  );
  @override
  late final GeneratedColumn<String> contactName = GeneratedColumn<String>(
    'contact_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _contactPhoneMeta = const VerificationMeta(
    'contactPhone',
  );
  @override
  late final GeneratedColumn<String> contactPhone = GeneratedColumn<String>(
    'contact_phone',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _coworkersJsonMeta = const VerificationMeta(
    'coworkersJson',
  );
  @override
  late final GeneratedColumn<String> coworkersJson = GeneratedColumn<String>(
    'coworkers_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _academicTermIdMeta = const VerificationMeta(
    'academicTermId',
  );
  @override
  late final GeneratedColumn<String> academicTermId = GeneratedColumn<String>(
    'academic_term_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES academic_term_rows (id) ON DELETE SET NULL',
    ),
  );
  static const VerificationMeta _weekdaysMeta = const VerificationMeta(
    'weekdays',
  );
  @override
  late final GeneratedColumn<String> weekdays = GeneratedColumn<String>(
    'weekdays',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _untilDateMeta = const VerificationMeta(
    'untilDate',
  );
  @override
  late final GeneratedColumn<String> untilDate = GeneratedColumn<String>(
    'until_date',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _exceptionDatesMeta = const VerificationMeta(
    'exceptionDates',
  );
  @override
  late final GeneratedColumn<String> exceptionDates = GeneratedColumn<String>(
    'exception_dates',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _isDayOffMeta = const VerificationMeta(
    'isDayOff',
  );
  @override
  late final GeneratedColumn<bool> isDayOff = GeneratedColumn<bool>(
    'is_day_off',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_day_off" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _workCategoryMeta = const VerificationMeta(
    'workCategory',
  );
  @override
  late final GeneratedColumn<int> workCategory = GeneratedColumn<int>(
    'work_category',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _deadlineTypeMeta = const VerificationMeta(
    'deadlineType',
  );
  @override
  late final GeneratedColumn<int> deadlineType = GeneratedColumn<int>(
    'deadline_type',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _allDayMeta = const VerificationMeta('allDay');
  @override
  late final GeneratedColumn<bool> allDay = GeneratedColumn<bool>(
    'all_day',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("all_day" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _importFormatMeta = const VerificationMeta(
    'importFormat',
  );
  @override
  late final GeneratedColumn<String> importFormat = GeneratedColumn<String>(
    'import_format',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _importUidMeta = const VerificationMeta(
    'importUid',
  );
  @override
  late final GeneratedColumn<String> importUid = GeneratedColumn<String>(
    'import_uid',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _importSourceNameMeta = const VerificationMeta(
    'importSourceName',
  );
  @override
  late final GeneratedColumn<String> importSourceName = GeneratedColumn<String>(
    'import_source_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _importSourceTextMeta = const VerificationMeta(
    'importSourceText',
  );
  @override
  late final GeneratedColumn<String> importSourceText = GeneratedColumn<String>(
    'import_source_text',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _importedAtMeta = const VerificationMeta(
    'importedAt',
  );
  @override
  late final GeneratedColumn<String> importedAt = GeneratedColumn<String>(
    'imported_at',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _reminderMinutesBeforeMeta =
      const VerificationMeta('reminderMinutesBefore');
  @override
  late final GeneratedColumn<int> reminderMinutesBefore = GeneratedColumn<int>(
    'reminder_minutes_before',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _isCompletedMeta = const VerificationMeta(
    'isCompleted',
  );
  @override
  late final GeneratedColumn<bool> isCompleted = GeneratedColumn<bool>(
    'is_completed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_completed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _actualIntervalsJsonMeta =
      const VerificationMeta('actualIntervalsJson');
  @override
  late final GeneratedColumn<String> actualIntervalsJson =
      GeneratedColumn<String>(
        'actual_intervals_json',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    kind,
    title,
    startDate,
    timeZoneId,
    code,
    codeMeaning,
    employerName,
    departmentName,
    jobRole,
    location,
    notes,
    reportingInstruction,
    supervisorName,
    supervisorPhone,
    contactName,
    contactPhone,
    coworkersJson,
    academicTermId,
    weekdays,
    untilDate,
    exceptionDates,
    isDayOff,
    workCategory,
    deadlineType,
    allDay,
    importFormat,
    importUid,
    importSourceName,
    importSourceText,
    importedAt,
    reminderMinutesBefore,
    isCompleted,
    actualIntervalsJson,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'schedule_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<ScheduleRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('start_date')) {
      context.handle(
        _startDateMeta,
        startDate.isAcceptableOrUnknown(data['start_date']!, _startDateMeta),
      );
    } else if (isInserting) {
      context.missing(_startDateMeta);
    }
    if (data.containsKey('time_zone_id')) {
      context.handle(
        _timeZoneIdMeta,
        timeZoneId.isAcceptableOrUnknown(
          data['time_zone_id']!,
          _timeZoneIdMeta,
        ),
      );
    }
    if (data.containsKey('code')) {
      context.handle(
        _codeMeta,
        code.isAcceptableOrUnknown(data['code']!, _codeMeta),
      );
    }
    if (data.containsKey('code_meaning')) {
      context.handle(
        _codeMeaningMeta,
        codeMeaning.isAcceptableOrUnknown(
          data['code_meaning']!,
          _codeMeaningMeta,
        ),
      );
    }
    if (data.containsKey('employer_name')) {
      context.handle(
        _employerNameMeta,
        employerName.isAcceptableOrUnknown(
          data['employer_name']!,
          _employerNameMeta,
        ),
      );
    }
    if (data.containsKey('department_name')) {
      context.handle(
        _departmentNameMeta,
        departmentName.isAcceptableOrUnknown(
          data['department_name']!,
          _departmentNameMeta,
        ),
      );
    }
    if (data.containsKey('job_role')) {
      context.handle(
        _jobRoleMeta,
        jobRole.isAcceptableOrUnknown(data['job_role']!, _jobRoleMeta),
      );
    }
    if (data.containsKey('location')) {
      context.handle(
        _locationMeta,
        location.isAcceptableOrUnknown(data['location']!, _locationMeta),
      );
    }
    if (data.containsKey('notes')) {
      context.handle(
        _notesMeta,
        notes.isAcceptableOrUnknown(data['notes']!, _notesMeta),
      );
    }
    if (data.containsKey('reporting_instruction')) {
      context.handle(
        _reportingInstructionMeta,
        reportingInstruction.isAcceptableOrUnknown(
          data['reporting_instruction']!,
          _reportingInstructionMeta,
        ),
      );
    }
    if (data.containsKey('supervisor_name')) {
      context.handle(
        _supervisorNameMeta,
        supervisorName.isAcceptableOrUnknown(
          data['supervisor_name']!,
          _supervisorNameMeta,
        ),
      );
    }
    if (data.containsKey('supervisor_phone')) {
      context.handle(
        _supervisorPhoneMeta,
        supervisorPhone.isAcceptableOrUnknown(
          data['supervisor_phone']!,
          _supervisorPhoneMeta,
        ),
      );
    }
    if (data.containsKey('contact_name')) {
      context.handle(
        _contactNameMeta,
        contactName.isAcceptableOrUnknown(
          data['contact_name']!,
          _contactNameMeta,
        ),
      );
    }
    if (data.containsKey('contact_phone')) {
      context.handle(
        _contactPhoneMeta,
        contactPhone.isAcceptableOrUnknown(
          data['contact_phone']!,
          _contactPhoneMeta,
        ),
      );
    }
    if (data.containsKey('coworkers_json')) {
      context.handle(
        _coworkersJsonMeta,
        coworkersJson.isAcceptableOrUnknown(
          data['coworkers_json']!,
          _coworkersJsonMeta,
        ),
      );
    }
    if (data.containsKey('academic_term_id')) {
      context.handle(
        _academicTermIdMeta,
        academicTermId.isAcceptableOrUnknown(
          data['academic_term_id']!,
          _academicTermIdMeta,
        ),
      );
    }
    if (data.containsKey('weekdays')) {
      context.handle(
        _weekdaysMeta,
        weekdays.isAcceptableOrUnknown(data['weekdays']!, _weekdaysMeta),
      );
    }
    if (data.containsKey('until_date')) {
      context.handle(
        _untilDateMeta,
        untilDate.isAcceptableOrUnknown(data['until_date']!, _untilDateMeta),
      );
    }
    if (data.containsKey('exception_dates')) {
      context.handle(
        _exceptionDatesMeta,
        exceptionDates.isAcceptableOrUnknown(
          data['exception_dates']!,
          _exceptionDatesMeta,
        ),
      );
    }
    if (data.containsKey('is_day_off')) {
      context.handle(
        _isDayOffMeta,
        isDayOff.isAcceptableOrUnknown(data['is_day_off']!, _isDayOffMeta),
      );
    }
    if (data.containsKey('work_category')) {
      context.handle(
        _workCategoryMeta,
        workCategory.isAcceptableOrUnknown(
          data['work_category']!,
          _workCategoryMeta,
        ),
      );
    }
    if (data.containsKey('deadline_type')) {
      context.handle(
        _deadlineTypeMeta,
        deadlineType.isAcceptableOrUnknown(
          data['deadline_type']!,
          _deadlineTypeMeta,
        ),
      );
    }
    if (data.containsKey('all_day')) {
      context.handle(
        _allDayMeta,
        allDay.isAcceptableOrUnknown(data['all_day']!, _allDayMeta),
      );
    }
    if (data.containsKey('import_format')) {
      context.handle(
        _importFormatMeta,
        importFormat.isAcceptableOrUnknown(
          data['import_format']!,
          _importFormatMeta,
        ),
      );
    }
    if (data.containsKey('import_uid')) {
      context.handle(
        _importUidMeta,
        importUid.isAcceptableOrUnknown(data['import_uid']!, _importUidMeta),
      );
    }
    if (data.containsKey('import_source_name')) {
      context.handle(
        _importSourceNameMeta,
        importSourceName.isAcceptableOrUnknown(
          data['import_source_name']!,
          _importSourceNameMeta,
        ),
      );
    }
    if (data.containsKey('import_source_text')) {
      context.handle(
        _importSourceTextMeta,
        importSourceText.isAcceptableOrUnknown(
          data['import_source_text']!,
          _importSourceTextMeta,
        ),
      );
    }
    if (data.containsKey('imported_at')) {
      context.handle(
        _importedAtMeta,
        importedAt.isAcceptableOrUnknown(data['imported_at']!, _importedAtMeta),
      );
    }
    if (data.containsKey('reminder_minutes_before')) {
      context.handle(
        _reminderMinutesBeforeMeta,
        reminderMinutesBefore.isAcceptableOrUnknown(
          data['reminder_minutes_before']!,
          _reminderMinutesBeforeMeta,
        ),
      );
    }
    if (data.containsKey('is_completed')) {
      context.handle(
        _isCompletedMeta,
        isCompleted.isAcceptableOrUnknown(
          data['is_completed']!,
          _isCompletedMeta,
        ),
      );
    }
    if (data.containsKey('actual_intervals_json')) {
      context.handle(
        _actualIntervalsJsonMeta,
        actualIntervalsJson.isAcceptableOrUnknown(
          data['actual_intervals_json']!,
          _actualIntervalsJsonMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ScheduleRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ScheduleRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}kind'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      startDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}start_date'],
      )!,
      timeZoneId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}time_zone_id'],
      ),
      code: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}code'],
      ),
      codeMeaning: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}code_meaning'],
      ),
      employerName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}employer_name'],
      ),
      departmentName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}department_name'],
      ),
      jobRole: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}job_role'],
      ),
      location: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}location'],
      ),
      notes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notes'],
      ),
      reportingInstruction: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reporting_instruction'],
      ),
      supervisorName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}supervisor_name'],
      ),
      supervisorPhone: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}supervisor_phone'],
      ),
      contactName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}contact_name'],
      ),
      contactPhone: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}contact_phone'],
      ),
      coworkersJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}coworkers_json'],
      )!,
      academicTermId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}academic_term_id'],
      ),
      weekdays: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}weekdays'],
      ),
      untilDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}until_date'],
      ),
      exceptionDates: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}exception_dates'],
      ),
      isDayOff: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_day_off'],
      )!,
      workCategory: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}work_category'],
      ),
      deadlineType: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}deadline_type'],
      ),
      allDay: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}all_day'],
      )!,
      importFormat: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}import_format'],
      ),
      importUid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}import_uid'],
      ),
      importSourceName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}import_source_name'],
      ),
      importSourceText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}import_source_text'],
      ),
      importedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}imported_at'],
      ),
      reminderMinutesBefore: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}reminder_minutes_before'],
      ),
      isCompleted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_completed'],
      )!,
      actualIntervalsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}actual_intervals_json'],
      ),
    );
  }

  @override
  $ScheduleRowsTable createAlias(String alias) {
    return $ScheduleRowsTable(attachedDatabase, alias);
  }
}

class ScheduleRow extends DataClass implements Insertable<ScheduleRow> {
  final String id;
  final int kind;
  final String title;
  final String startDate;
  final String? timeZoneId;
  final String? code;
  final String? codeMeaning;
  final String? employerName;
  final String? departmentName;
  final String? jobRole;
  final String? location;
  final String? notes;
  final String? reportingInstruction;
  final String? supervisorName;
  final String? supervisorPhone;
  final String? contactName;
  final String? contactPhone;
  final String coworkersJson;
  final String? academicTermId;
  final String? weekdays;
  final String? untilDate;
  final String? exceptionDates;
  final bool isDayOff;
  final int? workCategory;
  final int? deadlineType;
  final bool allDay;
  final String? importFormat;
  final String? importUid;
  final String? importSourceName;
  final String? importSourceText;
  final String? importedAt;
  final int? reminderMinutesBefore;
  final bool isCompleted;
  final String? actualIntervalsJson;
  const ScheduleRow({
    required this.id,
    required this.kind,
    required this.title,
    required this.startDate,
    this.timeZoneId,
    this.code,
    this.codeMeaning,
    this.employerName,
    this.departmentName,
    this.jobRole,
    this.location,
    this.notes,
    this.reportingInstruction,
    this.supervisorName,
    this.supervisorPhone,
    this.contactName,
    this.contactPhone,
    required this.coworkersJson,
    this.academicTermId,
    this.weekdays,
    this.untilDate,
    this.exceptionDates,
    required this.isDayOff,
    this.workCategory,
    this.deadlineType,
    required this.allDay,
    this.importFormat,
    this.importUid,
    this.importSourceName,
    this.importSourceText,
    this.importedAt,
    this.reminderMinutesBefore,
    required this.isCompleted,
    this.actualIntervalsJson,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['kind'] = Variable<int>(kind);
    map['title'] = Variable<String>(title);
    map['start_date'] = Variable<String>(startDate);
    if (!nullToAbsent || timeZoneId != null) {
      map['time_zone_id'] = Variable<String>(timeZoneId);
    }
    if (!nullToAbsent || code != null) {
      map['code'] = Variable<String>(code);
    }
    if (!nullToAbsent || codeMeaning != null) {
      map['code_meaning'] = Variable<String>(codeMeaning);
    }
    if (!nullToAbsent || employerName != null) {
      map['employer_name'] = Variable<String>(employerName);
    }
    if (!nullToAbsent || departmentName != null) {
      map['department_name'] = Variable<String>(departmentName);
    }
    if (!nullToAbsent || jobRole != null) {
      map['job_role'] = Variable<String>(jobRole);
    }
    if (!nullToAbsent || location != null) {
      map['location'] = Variable<String>(location);
    }
    if (!nullToAbsent || notes != null) {
      map['notes'] = Variable<String>(notes);
    }
    if (!nullToAbsent || reportingInstruction != null) {
      map['reporting_instruction'] = Variable<String>(reportingInstruction);
    }
    if (!nullToAbsent || supervisorName != null) {
      map['supervisor_name'] = Variable<String>(supervisorName);
    }
    if (!nullToAbsent || supervisorPhone != null) {
      map['supervisor_phone'] = Variable<String>(supervisorPhone);
    }
    if (!nullToAbsent || contactName != null) {
      map['contact_name'] = Variable<String>(contactName);
    }
    if (!nullToAbsent || contactPhone != null) {
      map['contact_phone'] = Variable<String>(contactPhone);
    }
    map['coworkers_json'] = Variable<String>(coworkersJson);
    if (!nullToAbsent || academicTermId != null) {
      map['academic_term_id'] = Variable<String>(academicTermId);
    }
    if (!nullToAbsent || weekdays != null) {
      map['weekdays'] = Variable<String>(weekdays);
    }
    if (!nullToAbsent || untilDate != null) {
      map['until_date'] = Variable<String>(untilDate);
    }
    if (!nullToAbsent || exceptionDates != null) {
      map['exception_dates'] = Variable<String>(exceptionDates);
    }
    map['is_day_off'] = Variable<bool>(isDayOff);
    if (!nullToAbsent || workCategory != null) {
      map['work_category'] = Variable<int>(workCategory);
    }
    if (!nullToAbsent || deadlineType != null) {
      map['deadline_type'] = Variable<int>(deadlineType);
    }
    map['all_day'] = Variable<bool>(allDay);
    if (!nullToAbsent || importFormat != null) {
      map['import_format'] = Variable<String>(importFormat);
    }
    if (!nullToAbsent || importUid != null) {
      map['import_uid'] = Variable<String>(importUid);
    }
    if (!nullToAbsent || importSourceName != null) {
      map['import_source_name'] = Variable<String>(importSourceName);
    }
    if (!nullToAbsent || importSourceText != null) {
      map['import_source_text'] = Variable<String>(importSourceText);
    }
    if (!nullToAbsent || importedAt != null) {
      map['imported_at'] = Variable<String>(importedAt);
    }
    if (!nullToAbsent || reminderMinutesBefore != null) {
      map['reminder_minutes_before'] = Variable<int>(reminderMinutesBefore);
    }
    map['is_completed'] = Variable<bool>(isCompleted);
    if (!nullToAbsent || actualIntervalsJson != null) {
      map['actual_intervals_json'] = Variable<String>(actualIntervalsJson);
    }
    return map;
  }

  ScheduleRowsCompanion toCompanion(bool nullToAbsent) {
    return ScheduleRowsCompanion(
      id: Value(id),
      kind: Value(kind),
      title: Value(title),
      startDate: Value(startDate),
      timeZoneId: timeZoneId == null && nullToAbsent
          ? const Value.absent()
          : Value(timeZoneId),
      code: code == null && nullToAbsent ? const Value.absent() : Value(code),
      codeMeaning: codeMeaning == null && nullToAbsent
          ? const Value.absent()
          : Value(codeMeaning),
      employerName: employerName == null && nullToAbsent
          ? const Value.absent()
          : Value(employerName),
      departmentName: departmentName == null && nullToAbsent
          ? const Value.absent()
          : Value(departmentName),
      jobRole: jobRole == null && nullToAbsent
          ? const Value.absent()
          : Value(jobRole),
      location: location == null && nullToAbsent
          ? const Value.absent()
          : Value(location),
      notes: notes == null && nullToAbsent
          ? const Value.absent()
          : Value(notes),
      reportingInstruction: reportingInstruction == null && nullToAbsent
          ? const Value.absent()
          : Value(reportingInstruction),
      supervisorName: supervisorName == null && nullToAbsent
          ? const Value.absent()
          : Value(supervisorName),
      supervisorPhone: supervisorPhone == null && nullToAbsent
          ? const Value.absent()
          : Value(supervisorPhone),
      contactName: contactName == null && nullToAbsent
          ? const Value.absent()
          : Value(contactName),
      contactPhone: contactPhone == null && nullToAbsent
          ? const Value.absent()
          : Value(contactPhone),
      coworkersJson: Value(coworkersJson),
      academicTermId: academicTermId == null && nullToAbsent
          ? const Value.absent()
          : Value(academicTermId),
      weekdays: weekdays == null && nullToAbsent
          ? const Value.absent()
          : Value(weekdays),
      untilDate: untilDate == null && nullToAbsent
          ? const Value.absent()
          : Value(untilDate),
      exceptionDates: exceptionDates == null && nullToAbsent
          ? const Value.absent()
          : Value(exceptionDates),
      isDayOff: Value(isDayOff),
      workCategory: workCategory == null && nullToAbsent
          ? const Value.absent()
          : Value(workCategory),
      deadlineType: deadlineType == null && nullToAbsent
          ? const Value.absent()
          : Value(deadlineType),
      allDay: Value(allDay),
      importFormat: importFormat == null && nullToAbsent
          ? const Value.absent()
          : Value(importFormat),
      importUid: importUid == null && nullToAbsent
          ? const Value.absent()
          : Value(importUid),
      importSourceName: importSourceName == null && nullToAbsent
          ? const Value.absent()
          : Value(importSourceName),
      importSourceText: importSourceText == null && nullToAbsent
          ? const Value.absent()
          : Value(importSourceText),
      importedAt: importedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(importedAt),
      reminderMinutesBefore: reminderMinutesBefore == null && nullToAbsent
          ? const Value.absent()
          : Value(reminderMinutesBefore),
      isCompleted: Value(isCompleted),
      actualIntervalsJson: actualIntervalsJson == null && nullToAbsent
          ? const Value.absent()
          : Value(actualIntervalsJson),
    );
  }

  factory ScheduleRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ScheduleRow(
      id: serializer.fromJson<String>(json['id']),
      kind: serializer.fromJson<int>(json['kind']),
      title: serializer.fromJson<String>(json['title']),
      startDate: serializer.fromJson<String>(json['startDate']),
      timeZoneId: serializer.fromJson<String?>(json['timeZoneId']),
      code: serializer.fromJson<String?>(json['code']),
      codeMeaning: serializer.fromJson<String?>(json['codeMeaning']),
      employerName: serializer.fromJson<String?>(json['employerName']),
      departmentName: serializer.fromJson<String?>(json['departmentName']),
      jobRole: serializer.fromJson<String?>(json['jobRole']),
      location: serializer.fromJson<String?>(json['location']),
      notes: serializer.fromJson<String?>(json['notes']),
      reportingInstruction: serializer.fromJson<String?>(
        json['reportingInstruction'],
      ),
      supervisorName: serializer.fromJson<String?>(json['supervisorName']),
      supervisorPhone: serializer.fromJson<String?>(json['supervisorPhone']),
      contactName: serializer.fromJson<String?>(json['contactName']),
      contactPhone: serializer.fromJson<String?>(json['contactPhone']),
      coworkersJson: serializer.fromJson<String>(json['coworkersJson']),
      academicTermId: serializer.fromJson<String?>(json['academicTermId']),
      weekdays: serializer.fromJson<String?>(json['weekdays']),
      untilDate: serializer.fromJson<String?>(json['untilDate']),
      exceptionDates: serializer.fromJson<String?>(json['exceptionDates']),
      isDayOff: serializer.fromJson<bool>(json['isDayOff']),
      workCategory: serializer.fromJson<int?>(json['workCategory']),
      deadlineType: serializer.fromJson<int?>(json['deadlineType']),
      allDay: serializer.fromJson<bool>(json['allDay']),
      importFormat: serializer.fromJson<String?>(json['importFormat']),
      importUid: serializer.fromJson<String?>(json['importUid']),
      importSourceName: serializer.fromJson<String?>(json['importSourceName']),
      importSourceText: serializer.fromJson<String?>(json['importSourceText']),
      importedAt: serializer.fromJson<String?>(json['importedAt']),
      reminderMinutesBefore: serializer.fromJson<int?>(
        json['reminderMinutesBefore'],
      ),
      isCompleted: serializer.fromJson<bool>(json['isCompleted']),
      actualIntervalsJson: serializer.fromJson<String?>(
        json['actualIntervalsJson'],
      ),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'kind': serializer.toJson<int>(kind),
      'title': serializer.toJson<String>(title),
      'startDate': serializer.toJson<String>(startDate),
      'timeZoneId': serializer.toJson<String?>(timeZoneId),
      'code': serializer.toJson<String?>(code),
      'codeMeaning': serializer.toJson<String?>(codeMeaning),
      'employerName': serializer.toJson<String?>(employerName),
      'departmentName': serializer.toJson<String?>(departmentName),
      'jobRole': serializer.toJson<String?>(jobRole),
      'location': serializer.toJson<String?>(location),
      'notes': serializer.toJson<String?>(notes),
      'reportingInstruction': serializer.toJson<String?>(reportingInstruction),
      'supervisorName': serializer.toJson<String?>(supervisorName),
      'supervisorPhone': serializer.toJson<String?>(supervisorPhone),
      'contactName': serializer.toJson<String?>(contactName),
      'contactPhone': serializer.toJson<String?>(contactPhone),
      'coworkersJson': serializer.toJson<String>(coworkersJson),
      'academicTermId': serializer.toJson<String?>(academicTermId),
      'weekdays': serializer.toJson<String?>(weekdays),
      'untilDate': serializer.toJson<String?>(untilDate),
      'exceptionDates': serializer.toJson<String?>(exceptionDates),
      'isDayOff': serializer.toJson<bool>(isDayOff),
      'workCategory': serializer.toJson<int?>(workCategory),
      'deadlineType': serializer.toJson<int?>(deadlineType),
      'allDay': serializer.toJson<bool>(allDay),
      'importFormat': serializer.toJson<String?>(importFormat),
      'importUid': serializer.toJson<String?>(importUid),
      'importSourceName': serializer.toJson<String?>(importSourceName),
      'importSourceText': serializer.toJson<String?>(importSourceText),
      'importedAt': serializer.toJson<String?>(importedAt),
      'reminderMinutesBefore': serializer.toJson<int?>(reminderMinutesBefore),
      'isCompleted': serializer.toJson<bool>(isCompleted),
      'actualIntervalsJson': serializer.toJson<String?>(actualIntervalsJson),
    };
  }

  ScheduleRow copyWith({
    String? id,
    int? kind,
    String? title,
    String? startDate,
    Value<String?> timeZoneId = const Value.absent(),
    Value<String?> code = const Value.absent(),
    Value<String?> codeMeaning = const Value.absent(),
    Value<String?> employerName = const Value.absent(),
    Value<String?> departmentName = const Value.absent(),
    Value<String?> jobRole = const Value.absent(),
    Value<String?> location = const Value.absent(),
    Value<String?> notes = const Value.absent(),
    Value<String?> reportingInstruction = const Value.absent(),
    Value<String?> supervisorName = const Value.absent(),
    Value<String?> supervisorPhone = const Value.absent(),
    Value<String?> contactName = const Value.absent(),
    Value<String?> contactPhone = const Value.absent(),
    String? coworkersJson,
    Value<String?> academicTermId = const Value.absent(),
    Value<String?> weekdays = const Value.absent(),
    Value<String?> untilDate = const Value.absent(),
    Value<String?> exceptionDates = const Value.absent(),
    bool? isDayOff,
    Value<int?> workCategory = const Value.absent(),
    Value<int?> deadlineType = const Value.absent(),
    bool? allDay,
    Value<String?> importFormat = const Value.absent(),
    Value<String?> importUid = const Value.absent(),
    Value<String?> importSourceName = const Value.absent(),
    Value<String?> importSourceText = const Value.absent(),
    Value<String?> importedAt = const Value.absent(),
    Value<int?> reminderMinutesBefore = const Value.absent(),
    bool? isCompleted,
    Value<String?> actualIntervalsJson = const Value.absent(),
  }) => ScheduleRow(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    title: title ?? this.title,
    startDate: startDate ?? this.startDate,
    timeZoneId: timeZoneId.present ? timeZoneId.value : this.timeZoneId,
    code: code.present ? code.value : this.code,
    codeMeaning: codeMeaning.present ? codeMeaning.value : this.codeMeaning,
    employerName: employerName.present ? employerName.value : this.employerName,
    departmentName: departmentName.present
        ? departmentName.value
        : this.departmentName,
    jobRole: jobRole.present ? jobRole.value : this.jobRole,
    location: location.present ? location.value : this.location,
    notes: notes.present ? notes.value : this.notes,
    reportingInstruction: reportingInstruction.present
        ? reportingInstruction.value
        : this.reportingInstruction,
    supervisorName: supervisorName.present
        ? supervisorName.value
        : this.supervisorName,
    supervisorPhone: supervisorPhone.present
        ? supervisorPhone.value
        : this.supervisorPhone,
    contactName: contactName.present ? contactName.value : this.contactName,
    contactPhone: contactPhone.present ? contactPhone.value : this.contactPhone,
    coworkersJson: coworkersJson ?? this.coworkersJson,
    academicTermId: academicTermId.present
        ? academicTermId.value
        : this.academicTermId,
    weekdays: weekdays.present ? weekdays.value : this.weekdays,
    untilDate: untilDate.present ? untilDate.value : this.untilDate,
    exceptionDates: exceptionDates.present
        ? exceptionDates.value
        : this.exceptionDates,
    isDayOff: isDayOff ?? this.isDayOff,
    workCategory: workCategory.present ? workCategory.value : this.workCategory,
    deadlineType: deadlineType.present ? deadlineType.value : this.deadlineType,
    allDay: allDay ?? this.allDay,
    importFormat: importFormat.present ? importFormat.value : this.importFormat,
    importUid: importUid.present ? importUid.value : this.importUid,
    importSourceName: importSourceName.present
        ? importSourceName.value
        : this.importSourceName,
    importSourceText: importSourceText.present
        ? importSourceText.value
        : this.importSourceText,
    importedAt: importedAt.present ? importedAt.value : this.importedAt,
    reminderMinutesBefore: reminderMinutesBefore.present
        ? reminderMinutesBefore.value
        : this.reminderMinutesBefore,
    isCompleted: isCompleted ?? this.isCompleted,
    actualIntervalsJson: actualIntervalsJson.present
        ? actualIntervalsJson.value
        : this.actualIntervalsJson,
  );
  ScheduleRow copyWithCompanion(ScheduleRowsCompanion data) {
    return ScheduleRow(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      title: data.title.present ? data.title.value : this.title,
      startDate: data.startDate.present ? data.startDate.value : this.startDate,
      timeZoneId: data.timeZoneId.present
          ? data.timeZoneId.value
          : this.timeZoneId,
      code: data.code.present ? data.code.value : this.code,
      codeMeaning: data.codeMeaning.present
          ? data.codeMeaning.value
          : this.codeMeaning,
      employerName: data.employerName.present
          ? data.employerName.value
          : this.employerName,
      departmentName: data.departmentName.present
          ? data.departmentName.value
          : this.departmentName,
      jobRole: data.jobRole.present ? data.jobRole.value : this.jobRole,
      location: data.location.present ? data.location.value : this.location,
      notes: data.notes.present ? data.notes.value : this.notes,
      reportingInstruction: data.reportingInstruction.present
          ? data.reportingInstruction.value
          : this.reportingInstruction,
      supervisorName: data.supervisorName.present
          ? data.supervisorName.value
          : this.supervisorName,
      supervisorPhone: data.supervisorPhone.present
          ? data.supervisorPhone.value
          : this.supervisorPhone,
      contactName: data.contactName.present
          ? data.contactName.value
          : this.contactName,
      contactPhone: data.contactPhone.present
          ? data.contactPhone.value
          : this.contactPhone,
      coworkersJson: data.coworkersJson.present
          ? data.coworkersJson.value
          : this.coworkersJson,
      academicTermId: data.academicTermId.present
          ? data.academicTermId.value
          : this.academicTermId,
      weekdays: data.weekdays.present ? data.weekdays.value : this.weekdays,
      untilDate: data.untilDate.present ? data.untilDate.value : this.untilDate,
      exceptionDates: data.exceptionDates.present
          ? data.exceptionDates.value
          : this.exceptionDates,
      isDayOff: data.isDayOff.present ? data.isDayOff.value : this.isDayOff,
      workCategory: data.workCategory.present
          ? data.workCategory.value
          : this.workCategory,
      deadlineType: data.deadlineType.present
          ? data.deadlineType.value
          : this.deadlineType,
      allDay: data.allDay.present ? data.allDay.value : this.allDay,
      importFormat: data.importFormat.present
          ? data.importFormat.value
          : this.importFormat,
      importUid: data.importUid.present ? data.importUid.value : this.importUid,
      importSourceName: data.importSourceName.present
          ? data.importSourceName.value
          : this.importSourceName,
      importSourceText: data.importSourceText.present
          ? data.importSourceText.value
          : this.importSourceText,
      importedAt: data.importedAt.present
          ? data.importedAt.value
          : this.importedAt,
      reminderMinutesBefore: data.reminderMinutesBefore.present
          ? data.reminderMinutesBefore.value
          : this.reminderMinutesBefore,
      isCompleted: data.isCompleted.present
          ? data.isCompleted.value
          : this.isCompleted,
      actualIntervalsJson: data.actualIntervalsJson.present
          ? data.actualIntervalsJson.value
          : this.actualIntervalsJson,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ScheduleRow(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('title: $title, ')
          ..write('startDate: $startDate, ')
          ..write('timeZoneId: $timeZoneId, ')
          ..write('code: $code, ')
          ..write('codeMeaning: $codeMeaning, ')
          ..write('employerName: $employerName, ')
          ..write('departmentName: $departmentName, ')
          ..write('jobRole: $jobRole, ')
          ..write('location: $location, ')
          ..write('notes: $notes, ')
          ..write('reportingInstruction: $reportingInstruction, ')
          ..write('supervisorName: $supervisorName, ')
          ..write('supervisorPhone: $supervisorPhone, ')
          ..write('contactName: $contactName, ')
          ..write('contactPhone: $contactPhone, ')
          ..write('coworkersJson: $coworkersJson, ')
          ..write('academicTermId: $academicTermId, ')
          ..write('weekdays: $weekdays, ')
          ..write('untilDate: $untilDate, ')
          ..write('exceptionDates: $exceptionDates, ')
          ..write('isDayOff: $isDayOff, ')
          ..write('workCategory: $workCategory, ')
          ..write('deadlineType: $deadlineType, ')
          ..write('allDay: $allDay, ')
          ..write('importFormat: $importFormat, ')
          ..write('importUid: $importUid, ')
          ..write('importSourceName: $importSourceName, ')
          ..write('importSourceText: $importSourceText, ')
          ..write('importedAt: $importedAt, ')
          ..write('reminderMinutesBefore: $reminderMinutesBefore, ')
          ..write('isCompleted: $isCompleted, ')
          ..write('actualIntervalsJson: $actualIntervalsJson')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    kind,
    title,
    startDate,
    timeZoneId,
    code,
    codeMeaning,
    employerName,
    departmentName,
    jobRole,
    location,
    notes,
    reportingInstruction,
    supervisorName,
    supervisorPhone,
    contactName,
    contactPhone,
    coworkersJson,
    academicTermId,
    weekdays,
    untilDate,
    exceptionDates,
    isDayOff,
    workCategory,
    deadlineType,
    allDay,
    importFormat,
    importUid,
    importSourceName,
    importSourceText,
    importedAt,
    reminderMinutesBefore,
    isCompleted,
    actualIntervalsJson,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ScheduleRow &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.title == this.title &&
          other.startDate == this.startDate &&
          other.timeZoneId == this.timeZoneId &&
          other.code == this.code &&
          other.codeMeaning == this.codeMeaning &&
          other.employerName == this.employerName &&
          other.departmentName == this.departmentName &&
          other.jobRole == this.jobRole &&
          other.location == this.location &&
          other.notes == this.notes &&
          other.reportingInstruction == this.reportingInstruction &&
          other.supervisorName == this.supervisorName &&
          other.supervisorPhone == this.supervisorPhone &&
          other.contactName == this.contactName &&
          other.contactPhone == this.contactPhone &&
          other.coworkersJson == this.coworkersJson &&
          other.academicTermId == this.academicTermId &&
          other.weekdays == this.weekdays &&
          other.untilDate == this.untilDate &&
          other.exceptionDates == this.exceptionDates &&
          other.isDayOff == this.isDayOff &&
          other.workCategory == this.workCategory &&
          other.deadlineType == this.deadlineType &&
          other.allDay == this.allDay &&
          other.importFormat == this.importFormat &&
          other.importUid == this.importUid &&
          other.importSourceName == this.importSourceName &&
          other.importSourceText == this.importSourceText &&
          other.importedAt == this.importedAt &&
          other.reminderMinutesBefore == this.reminderMinutesBefore &&
          other.isCompleted == this.isCompleted &&
          other.actualIntervalsJson == this.actualIntervalsJson);
}

class ScheduleRowsCompanion extends UpdateCompanion<ScheduleRow> {
  final Value<String> id;
  final Value<int> kind;
  final Value<String> title;
  final Value<String> startDate;
  final Value<String?> timeZoneId;
  final Value<String?> code;
  final Value<String?> codeMeaning;
  final Value<String?> employerName;
  final Value<String?> departmentName;
  final Value<String?> jobRole;
  final Value<String?> location;
  final Value<String?> notes;
  final Value<String?> reportingInstruction;
  final Value<String?> supervisorName;
  final Value<String?> supervisorPhone;
  final Value<String?> contactName;
  final Value<String?> contactPhone;
  final Value<String> coworkersJson;
  final Value<String?> academicTermId;
  final Value<String?> weekdays;
  final Value<String?> untilDate;
  final Value<String?> exceptionDates;
  final Value<bool> isDayOff;
  final Value<int?> workCategory;
  final Value<int?> deadlineType;
  final Value<bool> allDay;
  final Value<String?> importFormat;
  final Value<String?> importUid;
  final Value<String?> importSourceName;
  final Value<String?> importSourceText;
  final Value<String?> importedAt;
  final Value<int?> reminderMinutesBefore;
  final Value<bool> isCompleted;
  final Value<String?> actualIntervalsJson;
  final Value<int> rowid;
  const ScheduleRowsCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.title = const Value.absent(),
    this.startDate = const Value.absent(),
    this.timeZoneId = const Value.absent(),
    this.code = const Value.absent(),
    this.codeMeaning = const Value.absent(),
    this.employerName = const Value.absent(),
    this.departmentName = const Value.absent(),
    this.jobRole = const Value.absent(),
    this.location = const Value.absent(),
    this.notes = const Value.absent(),
    this.reportingInstruction = const Value.absent(),
    this.supervisorName = const Value.absent(),
    this.supervisorPhone = const Value.absent(),
    this.contactName = const Value.absent(),
    this.contactPhone = const Value.absent(),
    this.coworkersJson = const Value.absent(),
    this.academicTermId = const Value.absent(),
    this.weekdays = const Value.absent(),
    this.untilDate = const Value.absent(),
    this.exceptionDates = const Value.absent(),
    this.isDayOff = const Value.absent(),
    this.workCategory = const Value.absent(),
    this.deadlineType = const Value.absent(),
    this.allDay = const Value.absent(),
    this.importFormat = const Value.absent(),
    this.importUid = const Value.absent(),
    this.importSourceName = const Value.absent(),
    this.importSourceText = const Value.absent(),
    this.importedAt = const Value.absent(),
    this.reminderMinutesBefore = const Value.absent(),
    this.isCompleted = const Value.absent(),
    this.actualIntervalsJson = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ScheduleRowsCompanion.insert({
    required String id,
    required int kind,
    required String title,
    required String startDate,
    this.timeZoneId = const Value.absent(),
    this.code = const Value.absent(),
    this.codeMeaning = const Value.absent(),
    this.employerName = const Value.absent(),
    this.departmentName = const Value.absent(),
    this.jobRole = const Value.absent(),
    this.location = const Value.absent(),
    this.notes = const Value.absent(),
    this.reportingInstruction = const Value.absent(),
    this.supervisorName = const Value.absent(),
    this.supervisorPhone = const Value.absent(),
    this.contactName = const Value.absent(),
    this.contactPhone = const Value.absent(),
    this.coworkersJson = const Value.absent(),
    this.academicTermId = const Value.absent(),
    this.weekdays = const Value.absent(),
    this.untilDate = const Value.absent(),
    this.exceptionDates = const Value.absent(),
    this.isDayOff = const Value.absent(),
    this.workCategory = const Value.absent(),
    this.deadlineType = const Value.absent(),
    this.allDay = const Value.absent(),
    this.importFormat = const Value.absent(),
    this.importUid = const Value.absent(),
    this.importSourceName = const Value.absent(),
    this.importSourceText = const Value.absent(),
    this.importedAt = const Value.absent(),
    this.reminderMinutesBefore = const Value.absent(),
    this.isCompleted = const Value.absent(),
    this.actualIntervalsJson = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       kind = Value(kind),
       title = Value(title),
       startDate = Value(startDate);
  static Insertable<ScheduleRow> custom({
    Expression<String>? id,
    Expression<int>? kind,
    Expression<String>? title,
    Expression<String>? startDate,
    Expression<String>? timeZoneId,
    Expression<String>? code,
    Expression<String>? codeMeaning,
    Expression<String>? employerName,
    Expression<String>? departmentName,
    Expression<String>? jobRole,
    Expression<String>? location,
    Expression<String>? notes,
    Expression<String>? reportingInstruction,
    Expression<String>? supervisorName,
    Expression<String>? supervisorPhone,
    Expression<String>? contactName,
    Expression<String>? contactPhone,
    Expression<String>? coworkersJson,
    Expression<String>? academicTermId,
    Expression<String>? weekdays,
    Expression<String>? untilDate,
    Expression<String>? exceptionDates,
    Expression<bool>? isDayOff,
    Expression<int>? workCategory,
    Expression<int>? deadlineType,
    Expression<bool>? allDay,
    Expression<String>? importFormat,
    Expression<String>? importUid,
    Expression<String>? importSourceName,
    Expression<String>? importSourceText,
    Expression<String>? importedAt,
    Expression<int>? reminderMinutesBefore,
    Expression<bool>? isCompleted,
    Expression<String>? actualIntervalsJson,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (title != null) 'title': title,
      if (startDate != null) 'start_date': startDate,
      if (timeZoneId != null) 'time_zone_id': timeZoneId,
      if (code != null) 'code': code,
      if (codeMeaning != null) 'code_meaning': codeMeaning,
      if (employerName != null) 'employer_name': employerName,
      if (departmentName != null) 'department_name': departmentName,
      if (jobRole != null) 'job_role': jobRole,
      if (location != null) 'location': location,
      if (notes != null) 'notes': notes,
      if (reportingInstruction != null)
        'reporting_instruction': reportingInstruction,
      if (supervisorName != null) 'supervisor_name': supervisorName,
      if (supervisorPhone != null) 'supervisor_phone': supervisorPhone,
      if (contactName != null) 'contact_name': contactName,
      if (contactPhone != null) 'contact_phone': contactPhone,
      if (coworkersJson != null) 'coworkers_json': coworkersJson,
      if (academicTermId != null) 'academic_term_id': academicTermId,
      if (weekdays != null) 'weekdays': weekdays,
      if (untilDate != null) 'until_date': untilDate,
      if (exceptionDates != null) 'exception_dates': exceptionDates,
      if (isDayOff != null) 'is_day_off': isDayOff,
      if (workCategory != null) 'work_category': workCategory,
      if (deadlineType != null) 'deadline_type': deadlineType,
      if (allDay != null) 'all_day': allDay,
      if (importFormat != null) 'import_format': importFormat,
      if (importUid != null) 'import_uid': importUid,
      if (importSourceName != null) 'import_source_name': importSourceName,
      if (importSourceText != null) 'import_source_text': importSourceText,
      if (importedAt != null) 'imported_at': importedAt,
      if (reminderMinutesBefore != null)
        'reminder_minutes_before': reminderMinutesBefore,
      if (isCompleted != null) 'is_completed': isCompleted,
      if (actualIntervalsJson != null)
        'actual_intervals_json': actualIntervalsJson,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ScheduleRowsCompanion copyWith({
    Value<String>? id,
    Value<int>? kind,
    Value<String>? title,
    Value<String>? startDate,
    Value<String?>? timeZoneId,
    Value<String?>? code,
    Value<String?>? codeMeaning,
    Value<String?>? employerName,
    Value<String?>? departmentName,
    Value<String?>? jobRole,
    Value<String?>? location,
    Value<String?>? notes,
    Value<String?>? reportingInstruction,
    Value<String?>? supervisorName,
    Value<String?>? supervisorPhone,
    Value<String?>? contactName,
    Value<String?>? contactPhone,
    Value<String>? coworkersJson,
    Value<String?>? academicTermId,
    Value<String?>? weekdays,
    Value<String?>? untilDate,
    Value<String?>? exceptionDates,
    Value<bool>? isDayOff,
    Value<int?>? workCategory,
    Value<int?>? deadlineType,
    Value<bool>? allDay,
    Value<String?>? importFormat,
    Value<String?>? importUid,
    Value<String?>? importSourceName,
    Value<String?>? importSourceText,
    Value<String?>? importedAt,
    Value<int?>? reminderMinutesBefore,
    Value<bool>? isCompleted,
    Value<String?>? actualIntervalsJson,
    Value<int>? rowid,
  }) {
    return ScheduleRowsCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      title: title ?? this.title,
      startDate: startDate ?? this.startDate,
      timeZoneId: timeZoneId ?? this.timeZoneId,
      code: code ?? this.code,
      codeMeaning: codeMeaning ?? this.codeMeaning,
      employerName: employerName ?? this.employerName,
      departmentName: departmentName ?? this.departmentName,
      jobRole: jobRole ?? this.jobRole,
      location: location ?? this.location,
      notes: notes ?? this.notes,
      reportingInstruction: reportingInstruction ?? this.reportingInstruction,
      supervisorName: supervisorName ?? this.supervisorName,
      supervisorPhone: supervisorPhone ?? this.supervisorPhone,
      contactName: contactName ?? this.contactName,
      contactPhone: contactPhone ?? this.contactPhone,
      coworkersJson: coworkersJson ?? this.coworkersJson,
      academicTermId: academicTermId ?? this.academicTermId,
      weekdays: weekdays ?? this.weekdays,
      untilDate: untilDate ?? this.untilDate,
      exceptionDates: exceptionDates ?? this.exceptionDates,
      isDayOff: isDayOff ?? this.isDayOff,
      workCategory: workCategory ?? this.workCategory,
      deadlineType: deadlineType ?? this.deadlineType,
      allDay: allDay ?? this.allDay,
      importFormat: importFormat ?? this.importFormat,
      importUid: importUid ?? this.importUid,
      importSourceName: importSourceName ?? this.importSourceName,
      importSourceText: importSourceText ?? this.importSourceText,
      importedAt: importedAt ?? this.importedAt,
      reminderMinutesBefore:
          reminderMinutesBefore ?? this.reminderMinutesBefore,
      isCompleted: isCompleted ?? this.isCompleted,
      actualIntervalsJson: actualIntervalsJson ?? this.actualIntervalsJson,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (kind.present) {
      map['kind'] = Variable<int>(kind.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (startDate.present) {
      map['start_date'] = Variable<String>(startDate.value);
    }
    if (timeZoneId.present) {
      map['time_zone_id'] = Variable<String>(timeZoneId.value);
    }
    if (code.present) {
      map['code'] = Variable<String>(code.value);
    }
    if (codeMeaning.present) {
      map['code_meaning'] = Variable<String>(codeMeaning.value);
    }
    if (employerName.present) {
      map['employer_name'] = Variable<String>(employerName.value);
    }
    if (departmentName.present) {
      map['department_name'] = Variable<String>(departmentName.value);
    }
    if (jobRole.present) {
      map['job_role'] = Variable<String>(jobRole.value);
    }
    if (location.present) {
      map['location'] = Variable<String>(location.value);
    }
    if (notes.present) {
      map['notes'] = Variable<String>(notes.value);
    }
    if (reportingInstruction.present) {
      map['reporting_instruction'] = Variable<String>(
        reportingInstruction.value,
      );
    }
    if (supervisorName.present) {
      map['supervisor_name'] = Variable<String>(supervisorName.value);
    }
    if (supervisorPhone.present) {
      map['supervisor_phone'] = Variable<String>(supervisorPhone.value);
    }
    if (contactName.present) {
      map['contact_name'] = Variable<String>(contactName.value);
    }
    if (contactPhone.present) {
      map['contact_phone'] = Variable<String>(contactPhone.value);
    }
    if (coworkersJson.present) {
      map['coworkers_json'] = Variable<String>(coworkersJson.value);
    }
    if (academicTermId.present) {
      map['academic_term_id'] = Variable<String>(academicTermId.value);
    }
    if (weekdays.present) {
      map['weekdays'] = Variable<String>(weekdays.value);
    }
    if (untilDate.present) {
      map['until_date'] = Variable<String>(untilDate.value);
    }
    if (exceptionDates.present) {
      map['exception_dates'] = Variable<String>(exceptionDates.value);
    }
    if (isDayOff.present) {
      map['is_day_off'] = Variable<bool>(isDayOff.value);
    }
    if (workCategory.present) {
      map['work_category'] = Variable<int>(workCategory.value);
    }
    if (deadlineType.present) {
      map['deadline_type'] = Variable<int>(deadlineType.value);
    }
    if (allDay.present) {
      map['all_day'] = Variable<bool>(allDay.value);
    }
    if (importFormat.present) {
      map['import_format'] = Variable<String>(importFormat.value);
    }
    if (importUid.present) {
      map['import_uid'] = Variable<String>(importUid.value);
    }
    if (importSourceName.present) {
      map['import_source_name'] = Variable<String>(importSourceName.value);
    }
    if (importSourceText.present) {
      map['import_source_text'] = Variable<String>(importSourceText.value);
    }
    if (importedAt.present) {
      map['imported_at'] = Variable<String>(importedAt.value);
    }
    if (reminderMinutesBefore.present) {
      map['reminder_minutes_before'] = Variable<int>(
        reminderMinutesBefore.value,
      );
    }
    if (isCompleted.present) {
      map['is_completed'] = Variable<bool>(isCompleted.value);
    }
    if (actualIntervalsJson.present) {
      map['actual_intervals_json'] = Variable<String>(
        actualIntervalsJson.value,
      );
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ScheduleRowsCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('title: $title, ')
          ..write('startDate: $startDate, ')
          ..write('timeZoneId: $timeZoneId, ')
          ..write('code: $code, ')
          ..write('codeMeaning: $codeMeaning, ')
          ..write('employerName: $employerName, ')
          ..write('departmentName: $departmentName, ')
          ..write('jobRole: $jobRole, ')
          ..write('location: $location, ')
          ..write('notes: $notes, ')
          ..write('reportingInstruction: $reportingInstruction, ')
          ..write('supervisorName: $supervisorName, ')
          ..write('supervisorPhone: $supervisorPhone, ')
          ..write('contactName: $contactName, ')
          ..write('contactPhone: $contactPhone, ')
          ..write('coworkersJson: $coworkersJson, ')
          ..write('academicTermId: $academicTermId, ')
          ..write('weekdays: $weekdays, ')
          ..write('untilDate: $untilDate, ')
          ..write('exceptionDates: $exceptionDates, ')
          ..write('isDayOff: $isDayOff, ')
          ..write('workCategory: $workCategory, ')
          ..write('deadlineType: $deadlineType, ')
          ..write('allDay: $allDay, ')
          ..write('importFormat: $importFormat, ')
          ..write('importUid: $importUid, ')
          ..write('importSourceName: $importSourceName, ')
          ..write('importSourceText: $importSourceText, ')
          ..write('importedAt: $importedAt, ')
          ..write('reminderMinutesBefore: $reminderMinutesBefore, ')
          ..write('isCompleted: $isCompleted, ')
          ..write('actualIntervalsJson: $actualIntervalsJson, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $IntervalRowsTable extends IntervalRows
    with TableInfo<$IntervalRowsTable, IntervalRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $IntervalRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _rowIdMeta = const VerificationMeta('rowId');
  @override
  late final GeneratedColumn<int> rowId = GeneratedColumn<int>(
    'row_id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _itemIdMeta = const VerificationMeta('itemId');
  @override
  late final GeneratedColumn<String> itemId = GeneratedColumn<String>(
    'item_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES schedule_rows (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _startDayOffsetMeta = const VerificationMeta(
    'startDayOffset',
  );
  @override
  late final GeneratedColumn<int> startDayOffset = GeneratedColumn<int>(
    'start_day_offset',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startMinuteMeta = const VerificationMeta(
    'startMinute',
  );
  @override
  late final GeneratedColumn<int> startMinute = GeneratedColumn<int>(
    'start_minute',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _endDayOffsetMeta = const VerificationMeta(
    'endDayOffset',
  );
  @override
  late final GeneratedColumn<int> endDayOffset = GeneratedColumn<int>(
    'end_day_offset',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _endMinuteMeta = const VerificationMeta(
    'endMinute',
  );
  @override
  late final GeneratedColumn<int> endMinute = GeneratedColumn<int>(
    'end_minute',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startFoldChoiceMeta = const VerificationMeta(
    'startFoldChoice',
  );
  @override
  late final GeneratedColumn<String> startFoldChoice = GeneratedColumn<String>(
    'start_fold_choice',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _endFoldChoiceMeta = const VerificationMeta(
    'endFoldChoice',
  );
  @override
  late final GeneratedColumn<String> endFoldChoice = GeneratedColumn<String>(
    'end_fold_choice',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    rowId,
    itemId,
    startDayOffset,
    startMinute,
    endDayOffset,
    endMinute,
    startFoldChoice,
    endFoldChoice,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'interval_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<IntervalRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('row_id')) {
      context.handle(
        _rowIdMeta,
        rowId.isAcceptableOrUnknown(data['row_id']!, _rowIdMeta),
      );
    }
    if (data.containsKey('item_id')) {
      context.handle(
        _itemIdMeta,
        itemId.isAcceptableOrUnknown(data['item_id']!, _itemIdMeta),
      );
    } else if (isInserting) {
      context.missing(_itemIdMeta);
    }
    if (data.containsKey('start_day_offset')) {
      context.handle(
        _startDayOffsetMeta,
        startDayOffset.isAcceptableOrUnknown(
          data['start_day_offset']!,
          _startDayOffsetMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_startDayOffsetMeta);
    }
    if (data.containsKey('start_minute')) {
      context.handle(
        _startMinuteMeta,
        startMinute.isAcceptableOrUnknown(
          data['start_minute']!,
          _startMinuteMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_startMinuteMeta);
    }
    if (data.containsKey('end_day_offset')) {
      context.handle(
        _endDayOffsetMeta,
        endDayOffset.isAcceptableOrUnknown(
          data['end_day_offset']!,
          _endDayOffsetMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_endDayOffsetMeta);
    }
    if (data.containsKey('end_minute')) {
      context.handle(
        _endMinuteMeta,
        endMinute.isAcceptableOrUnknown(data['end_minute']!, _endMinuteMeta),
      );
    } else if (isInserting) {
      context.missing(_endMinuteMeta);
    }
    if (data.containsKey('start_fold_choice')) {
      context.handle(
        _startFoldChoiceMeta,
        startFoldChoice.isAcceptableOrUnknown(
          data['start_fold_choice']!,
          _startFoldChoiceMeta,
        ),
      );
    }
    if (data.containsKey('end_fold_choice')) {
      context.handle(
        _endFoldChoiceMeta,
        endFoldChoice.isAcceptableOrUnknown(
          data['end_fold_choice']!,
          _endFoldChoiceMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {rowId};
  @override
  IntervalRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return IntervalRow(
      rowId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}row_id'],
      )!,
      itemId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}item_id'],
      )!,
      startDayOffset: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}start_day_offset'],
      )!,
      startMinute: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}start_minute'],
      )!,
      endDayOffset: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}end_day_offset'],
      )!,
      endMinute: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}end_minute'],
      )!,
      startFoldChoice: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}start_fold_choice'],
      ),
      endFoldChoice: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}end_fold_choice'],
      ),
    );
  }

  @override
  $IntervalRowsTable createAlias(String alias) {
    return $IntervalRowsTable(attachedDatabase, alias);
  }
}

class IntervalRow extends DataClass implements Insertable<IntervalRow> {
  final int rowId;
  final String itemId;
  final int startDayOffset;
  final int startMinute;
  final int endDayOffset;
  final int endMinute;
  final String? startFoldChoice;
  final String? endFoldChoice;
  const IntervalRow({
    required this.rowId,
    required this.itemId,
    required this.startDayOffset,
    required this.startMinute,
    required this.endDayOffset,
    required this.endMinute,
    this.startFoldChoice,
    this.endFoldChoice,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['row_id'] = Variable<int>(rowId);
    map['item_id'] = Variable<String>(itemId);
    map['start_day_offset'] = Variable<int>(startDayOffset);
    map['start_minute'] = Variable<int>(startMinute);
    map['end_day_offset'] = Variable<int>(endDayOffset);
    map['end_minute'] = Variable<int>(endMinute);
    if (!nullToAbsent || startFoldChoice != null) {
      map['start_fold_choice'] = Variable<String>(startFoldChoice);
    }
    if (!nullToAbsent || endFoldChoice != null) {
      map['end_fold_choice'] = Variable<String>(endFoldChoice);
    }
    return map;
  }

  IntervalRowsCompanion toCompanion(bool nullToAbsent) {
    return IntervalRowsCompanion(
      rowId: Value(rowId),
      itemId: Value(itemId),
      startDayOffset: Value(startDayOffset),
      startMinute: Value(startMinute),
      endDayOffset: Value(endDayOffset),
      endMinute: Value(endMinute),
      startFoldChoice: startFoldChoice == null && nullToAbsent
          ? const Value.absent()
          : Value(startFoldChoice),
      endFoldChoice: endFoldChoice == null && nullToAbsent
          ? const Value.absent()
          : Value(endFoldChoice),
    );
  }

  factory IntervalRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return IntervalRow(
      rowId: serializer.fromJson<int>(json['rowId']),
      itemId: serializer.fromJson<String>(json['itemId']),
      startDayOffset: serializer.fromJson<int>(json['startDayOffset']),
      startMinute: serializer.fromJson<int>(json['startMinute']),
      endDayOffset: serializer.fromJson<int>(json['endDayOffset']),
      endMinute: serializer.fromJson<int>(json['endMinute']),
      startFoldChoice: serializer.fromJson<String?>(json['startFoldChoice']),
      endFoldChoice: serializer.fromJson<String?>(json['endFoldChoice']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'rowId': serializer.toJson<int>(rowId),
      'itemId': serializer.toJson<String>(itemId),
      'startDayOffset': serializer.toJson<int>(startDayOffset),
      'startMinute': serializer.toJson<int>(startMinute),
      'endDayOffset': serializer.toJson<int>(endDayOffset),
      'endMinute': serializer.toJson<int>(endMinute),
      'startFoldChoice': serializer.toJson<String?>(startFoldChoice),
      'endFoldChoice': serializer.toJson<String?>(endFoldChoice),
    };
  }

  IntervalRow copyWith({
    int? rowId,
    String? itemId,
    int? startDayOffset,
    int? startMinute,
    int? endDayOffset,
    int? endMinute,
    Value<String?> startFoldChoice = const Value.absent(),
    Value<String?> endFoldChoice = const Value.absent(),
  }) => IntervalRow(
    rowId: rowId ?? this.rowId,
    itemId: itemId ?? this.itemId,
    startDayOffset: startDayOffset ?? this.startDayOffset,
    startMinute: startMinute ?? this.startMinute,
    endDayOffset: endDayOffset ?? this.endDayOffset,
    endMinute: endMinute ?? this.endMinute,
    startFoldChoice: startFoldChoice.present
        ? startFoldChoice.value
        : this.startFoldChoice,
    endFoldChoice: endFoldChoice.present
        ? endFoldChoice.value
        : this.endFoldChoice,
  );
  IntervalRow copyWithCompanion(IntervalRowsCompanion data) {
    return IntervalRow(
      rowId: data.rowId.present ? data.rowId.value : this.rowId,
      itemId: data.itemId.present ? data.itemId.value : this.itemId,
      startDayOffset: data.startDayOffset.present
          ? data.startDayOffset.value
          : this.startDayOffset,
      startMinute: data.startMinute.present
          ? data.startMinute.value
          : this.startMinute,
      endDayOffset: data.endDayOffset.present
          ? data.endDayOffset.value
          : this.endDayOffset,
      endMinute: data.endMinute.present ? data.endMinute.value : this.endMinute,
      startFoldChoice: data.startFoldChoice.present
          ? data.startFoldChoice.value
          : this.startFoldChoice,
      endFoldChoice: data.endFoldChoice.present
          ? data.endFoldChoice.value
          : this.endFoldChoice,
    );
  }

  @override
  String toString() {
    return (StringBuffer('IntervalRow(')
          ..write('rowId: $rowId, ')
          ..write('itemId: $itemId, ')
          ..write('startDayOffset: $startDayOffset, ')
          ..write('startMinute: $startMinute, ')
          ..write('endDayOffset: $endDayOffset, ')
          ..write('endMinute: $endMinute, ')
          ..write('startFoldChoice: $startFoldChoice, ')
          ..write('endFoldChoice: $endFoldChoice')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    rowId,
    itemId,
    startDayOffset,
    startMinute,
    endDayOffset,
    endMinute,
    startFoldChoice,
    endFoldChoice,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is IntervalRow &&
          other.rowId == this.rowId &&
          other.itemId == this.itemId &&
          other.startDayOffset == this.startDayOffset &&
          other.startMinute == this.startMinute &&
          other.endDayOffset == this.endDayOffset &&
          other.endMinute == this.endMinute &&
          other.startFoldChoice == this.startFoldChoice &&
          other.endFoldChoice == this.endFoldChoice);
}

class IntervalRowsCompanion extends UpdateCompanion<IntervalRow> {
  final Value<int> rowId;
  final Value<String> itemId;
  final Value<int> startDayOffset;
  final Value<int> startMinute;
  final Value<int> endDayOffset;
  final Value<int> endMinute;
  final Value<String?> startFoldChoice;
  final Value<String?> endFoldChoice;
  const IntervalRowsCompanion({
    this.rowId = const Value.absent(),
    this.itemId = const Value.absent(),
    this.startDayOffset = const Value.absent(),
    this.startMinute = const Value.absent(),
    this.endDayOffset = const Value.absent(),
    this.endMinute = const Value.absent(),
    this.startFoldChoice = const Value.absent(),
    this.endFoldChoice = const Value.absent(),
  });
  IntervalRowsCompanion.insert({
    this.rowId = const Value.absent(),
    required String itemId,
    required int startDayOffset,
    required int startMinute,
    required int endDayOffset,
    required int endMinute,
    this.startFoldChoice = const Value.absent(),
    this.endFoldChoice = const Value.absent(),
  }) : itemId = Value(itemId),
       startDayOffset = Value(startDayOffset),
       startMinute = Value(startMinute),
       endDayOffset = Value(endDayOffset),
       endMinute = Value(endMinute);
  static Insertable<IntervalRow> custom({
    Expression<int>? rowId,
    Expression<String>? itemId,
    Expression<int>? startDayOffset,
    Expression<int>? startMinute,
    Expression<int>? endDayOffset,
    Expression<int>? endMinute,
    Expression<String>? startFoldChoice,
    Expression<String>? endFoldChoice,
  }) {
    return RawValuesInsertable({
      if (rowId != null) 'row_id': rowId,
      if (itemId != null) 'item_id': itemId,
      if (startDayOffset != null) 'start_day_offset': startDayOffset,
      if (startMinute != null) 'start_minute': startMinute,
      if (endDayOffset != null) 'end_day_offset': endDayOffset,
      if (endMinute != null) 'end_minute': endMinute,
      if (startFoldChoice != null) 'start_fold_choice': startFoldChoice,
      if (endFoldChoice != null) 'end_fold_choice': endFoldChoice,
    });
  }

  IntervalRowsCompanion copyWith({
    Value<int>? rowId,
    Value<String>? itemId,
    Value<int>? startDayOffset,
    Value<int>? startMinute,
    Value<int>? endDayOffset,
    Value<int>? endMinute,
    Value<String?>? startFoldChoice,
    Value<String?>? endFoldChoice,
  }) {
    return IntervalRowsCompanion(
      rowId: rowId ?? this.rowId,
      itemId: itemId ?? this.itemId,
      startDayOffset: startDayOffset ?? this.startDayOffset,
      startMinute: startMinute ?? this.startMinute,
      endDayOffset: endDayOffset ?? this.endDayOffset,
      endMinute: endMinute ?? this.endMinute,
      startFoldChoice: startFoldChoice ?? this.startFoldChoice,
      endFoldChoice: endFoldChoice ?? this.endFoldChoice,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (rowId.present) {
      map['row_id'] = Variable<int>(rowId.value);
    }
    if (itemId.present) {
      map['item_id'] = Variable<String>(itemId.value);
    }
    if (startDayOffset.present) {
      map['start_day_offset'] = Variable<int>(startDayOffset.value);
    }
    if (startMinute.present) {
      map['start_minute'] = Variable<int>(startMinute.value);
    }
    if (endDayOffset.present) {
      map['end_day_offset'] = Variable<int>(endDayOffset.value);
    }
    if (endMinute.present) {
      map['end_minute'] = Variable<int>(endMinute.value);
    }
    if (startFoldChoice.present) {
      map['start_fold_choice'] = Variable<String>(startFoldChoice.value);
    }
    if (endFoldChoice.present) {
      map['end_fold_choice'] = Variable<String>(endFoldChoice.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('IntervalRowsCompanion(')
          ..write('rowId: $rowId, ')
          ..write('itemId: $itemId, ')
          ..write('startDayOffset: $startDayOffset, ')
          ..write('startMinute: $startMinute, ')
          ..write('endDayOffset: $endDayOffset, ')
          ..write('endMinute: $endMinute, ')
          ..write('startFoldChoice: $startFoldChoice, ')
          ..write('endFoldChoice: $endFoldChoice')
          ..write(')'))
        .toString();
  }
}

class $PreferenceRowsTable extends PreferenceRows
    with TableInfo<$PreferenceRowsTable, PreferenceRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PreferenceRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'preference_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<PreferenceRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  PreferenceRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PreferenceRow(
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $PreferenceRowsTable createAlias(String alias) {
    return $PreferenceRowsTable(attachedDatabase, alias);
  }
}

class PreferenceRow extends DataClass implements Insertable<PreferenceRow> {
  final String key;
  final String value;
  const PreferenceRow({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  PreferenceRowsCompanion toCompanion(bool nullToAbsent) {
    return PreferenceRowsCompanion(key: Value(key), value: Value(value));
  }

  factory PreferenceRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PreferenceRow(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  PreferenceRow copyWith({String? key, String? value}) =>
      PreferenceRow(key: key ?? this.key, value: value ?? this.value);
  PreferenceRow copyWithCompanion(PreferenceRowsCompanion data) {
    return PreferenceRow(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PreferenceRow(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PreferenceRow &&
          other.key == this.key &&
          other.value == this.value);
}

class PreferenceRowsCompanion extends UpdateCompanion<PreferenceRow> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const PreferenceRowsCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PreferenceRowsCompanion.insert({
    required String key,
    required String value,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       value = Value(value);
  static Insertable<PreferenceRow> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PreferenceRowsCompanion copyWith({
    Value<String>? key,
    Value<String>? value,
    Value<int>? rowid,
  }) {
    return PreferenceRowsCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PreferenceRowsCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WorkCodeLegendRowsTable extends WorkCodeLegendRows
    with TableInfo<$WorkCodeLegendRowsTable, WorkCodeLegendRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WorkCodeLegendRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _employerMeta = const VerificationMeta(
    'employer',
  );
  @override
  late final GeneratedColumn<String> employer = GeneratedColumn<String>(
    'employer',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _codeMeta = const VerificationMeta('code');
  @override
  late final GeneratedColumn<String> code = GeneratedColumn<String>(
    'code',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _meaningMeta = const VerificationMeta(
    'meaning',
  );
  @override
  late final GeneratedColumn<String> meaning = GeneratedColumn<String>(
    'meaning',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startMinuteMeta = const VerificationMeta(
    'startMinute',
  );
  @override
  late final GeneratedColumn<int> startMinute = GeneratedColumn<int>(
    'start_minute',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _endMinuteMeta = const VerificationMeta(
    'endMinute',
  );
  @override
  late final GeneratedColumn<int> endMinute = GeneratedColumn<int>(
    'end_minute',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _flightIdsJsonMeta = const VerificationMeta(
    'flightIdsJson',
  );
  @override
  late final GeneratedColumn<String> flightIdsJson = GeneratedColumn<String>(
    'flight_ids_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _timeWindowsJsonMeta = const VerificationMeta(
    'timeWindowsJson',
  );
  @override
  late final GeneratedColumn<String> timeWindowsJson = GeneratedColumn<String>(
    'time_windows_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _effectiveStartDateMeta =
      const VerificationMeta('effectiveStartDate');
  @override
  late final GeneratedColumn<String> effectiveStartDate =
      GeneratedColumn<String>(
        'effective_start_date',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _effectiveEndDateMeta = const VerificationMeta(
    'effectiveEndDate',
  );
  @override
  late final GeneratedColumn<String> effectiveEndDate = GeneratedColumn<String>(
    'effective_end_date',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    employer,
    code,
    meaning,
    startMinute,
    endMinute,
    flightIdsJson,
    timeWindowsJson,
    effectiveStartDate,
    effectiveEndDate,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'work_code_legend_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<WorkCodeLegendRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('employer')) {
      context.handle(
        _employerMeta,
        employer.isAcceptableOrUnknown(data['employer']!, _employerMeta),
      );
    } else if (isInserting) {
      context.missing(_employerMeta);
    }
    if (data.containsKey('code')) {
      context.handle(
        _codeMeta,
        code.isAcceptableOrUnknown(data['code']!, _codeMeta),
      );
    } else if (isInserting) {
      context.missing(_codeMeta);
    }
    if (data.containsKey('meaning')) {
      context.handle(
        _meaningMeta,
        meaning.isAcceptableOrUnknown(data['meaning']!, _meaningMeta),
      );
    } else if (isInserting) {
      context.missing(_meaningMeta);
    }
    if (data.containsKey('start_minute')) {
      context.handle(
        _startMinuteMeta,
        startMinute.isAcceptableOrUnknown(
          data['start_minute']!,
          _startMinuteMeta,
        ),
      );
    }
    if (data.containsKey('end_minute')) {
      context.handle(
        _endMinuteMeta,
        endMinute.isAcceptableOrUnknown(data['end_minute']!, _endMinuteMeta),
      );
    }
    if (data.containsKey('flight_ids_json')) {
      context.handle(
        _flightIdsJsonMeta,
        flightIdsJson.isAcceptableOrUnknown(
          data['flight_ids_json']!,
          _flightIdsJsonMeta,
        ),
      );
    }
    if (data.containsKey('time_windows_json')) {
      context.handle(
        _timeWindowsJsonMeta,
        timeWindowsJson.isAcceptableOrUnknown(
          data['time_windows_json']!,
          _timeWindowsJsonMeta,
        ),
      );
    }
    if (data.containsKey('effective_start_date')) {
      context.handle(
        _effectiveStartDateMeta,
        effectiveStartDate.isAcceptableOrUnknown(
          data['effective_start_date']!,
          _effectiveStartDateMeta,
        ),
      );
    }
    if (data.containsKey('effective_end_date')) {
      context.handle(
        _effectiveEndDateMeta,
        effectiveEndDate.isAcceptableOrUnknown(
          data['effective_end_date']!,
          _effectiveEndDateMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  WorkCodeLegendRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WorkCodeLegendRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      employer: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}employer'],
      )!,
      code: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}code'],
      )!,
      meaning: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}meaning'],
      )!,
      startMinute: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}start_minute'],
      ),
      endMinute: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}end_minute'],
      ),
      flightIdsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}flight_ids_json'],
      )!,
      timeWindowsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}time_windows_json'],
      )!,
      effectiveStartDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}effective_start_date'],
      ),
      effectiveEndDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}effective_end_date'],
      ),
    );
  }

  @override
  $WorkCodeLegendRowsTable createAlias(String alias) {
    return $WorkCodeLegendRowsTable(attachedDatabase, alias);
  }
}

class WorkCodeLegendRow extends DataClass
    implements Insertable<WorkCodeLegendRow> {
  final String id;
  final String employer;
  final String code;
  final String meaning;
  final int? startMinute;
  final int? endMinute;
  final String flightIdsJson;
  final String timeWindowsJson;
  final String? effectiveStartDate;
  final String? effectiveEndDate;
  const WorkCodeLegendRow({
    required this.id,
    required this.employer,
    required this.code,
    required this.meaning,
    this.startMinute,
    this.endMinute,
    required this.flightIdsJson,
    required this.timeWindowsJson,
    this.effectiveStartDate,
    this.effectiveEndDate,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['employer'] = Variable<String>(employer);
    map['code'] = Variable<String>(code);
    map['meaning'] = Variable<String>(meaning);
    if (!nullToAbsent || startMinute != null) {
      map['start_minute'] = Variable<int>(startMinute);
    }
    if (!nullToAbsent || endMinute != null) {
      map['end_minute'] = Variable<int>(endMinute);
    }
    map['flight_ids_json'] = Variable<String>(flightIdsJson);
    map['time_windows_json'] = Variable<String>(timeWindowsJson);
    if (!nullToAbsent || effectiveStartDate != null) {
      map['effective_start_date'] = Variable<String>(effectiveStartDate);
    }
    if (!nullToAbsent || effectiveEndDate != null) {
      map['effective_end_date'] = Variable<String>(effectiveEndDate);
    }
    return map;
  }

  WorkCodeLegendRowsCompanion toCompanion(bool nullToAbsent) {
    return WorkCodeLegendRowsCompanion(
      id: Value(id),
      employer: Value(employer),
      code: Value(code),
      meaning: Value(meaning),
      startMinute: startMinute == null && nullToAbsent
          ? const Value.absent()
          : Value(startMinute),
      endMinute: endMinute == null && nullToAbsent
          ? const Value.absent()
          : Value(endMinute),
      flightIdsJson: Value(flightIdsJson),
      timeWindowsJson: Value(timeWindowsJson),
      effectiveStartDate: effectiveStartDate == null && nullToAbsent
          ? const Value.absent()
          : Value(effectiveStartDate),
      effectiveEndDate: effectiveEndDate == null && nullToAbsent
          ? const Value.absent()
          : Value(effectiveEndDate),
    );
  }

  factory WorkCodeLegendRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WorkCodeLegendRow(
      id: serializer.fromJson<String>(json['id']),
      employer: serializer.fromJson<String>(json['employer']),
      code: serializer.fromJson<String>(json['code']),
      meaning: serializer.fromJson<String>(json['meaning']),
      startMinute: serializer.fromJson<int?>(json['startMinute']),
      endMinute: serializer.fromJson<int?>(json['endMinute']),
      flightIdsJson: serializer.fromJson<String>(json['flightIdsJson']),
      timeWindowsJson: serializer.fromJson<String>(json['timeWindowsJson']),
      effectiveStartDate: serializer.fromJson<String?>(
        json['effectiveStartDate'],
      ),
      effectiveEndDate: serializer.fromJson<String?>(json['effectiveEndDate']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'employer': serializer.toJson<String>(employer),
      'code': serializer.toJson<String>(code),
      'meaning': serializer.toJson<String>(meaning),
      'startMinute': serializer.toJson<int?>(startMinute),
      'endMinute': serializer.toJson<int?>(endMinute),
      'flightIdsJson': serializer.toJson<String>(flightIdsJson),
      'timeWindowsJson': serializer.toJson<String>(timeWindowsJson),
      'effectiveStartDate': serializer.toJson<String?>(effectiveStartDate),
      'effectiveEndDate': serializer.toJson<String?>(effectiveEndDate),
    };
  }

  WorkCodeLegendRow copyWith({
    String? id,
    String? employer,
    String? code,
    String? meaning,
    Value<int?> startMinute = const Value.absent(),
    Value<int?> endMinute = const Value.absent(),
    String? flightIdsJson,
    String? timeWindowsJson,
    Value<String?> effectiveStartDate = const Value.absent(),
    Value<String?> effectiveEndDate = const Value.absent(),
  }) => WorkCodeLegendRow(
    id: id ?? this.id,
    employer: employer ?? this.employer,
    code: code ?? this.code,
    meaning: meaning ?? this.meaning,
    startMinute: startMinute.present ? startMinute.value : this.startMinute,
    endMinute: endMinute.present ? endMinute.value : this.endMinute,
    flightIdsJson: flightIdsJson ?? this.flightIdsJson,
    timeWindowsJson: timeWindowsJson ?? this.timeWindowsJson,
    effectiveStartDate: effectiveStartDate.present
        ? effectiveStartDate.value
        : this.effectiveStartDate,
    effectiveEndDate: effectiveEndDate.present
        ? effectiveEndDate.value
        : this.effectiveEndDate,
  );
  WorkCodeLegendRow copyWithCompanion(WorkCodeLegendRowsCompanion data) {
    return WorkCodeLegendRow(
      id: data.id.present ? data.id.value : this.id,
      employer: data.employer.present ? data.employer.value : this.employer,
      code: data.code.present ? data.code.value : this.code,
      meaning: data.meaning.present ? data.meaning.value : this.meaning,
      startMinute: data.startMinute.present
          ? data.startMinute.value
          : this.startMinute,
      endMinute: data.endMinute.present ? data.endMinute.value : this.endMinute,
      flightIdsJson: data.flightIdsJson.present
          ? data.flightIdsJson.value
          : this.flightIdsJson,
      timeWindowsJson: data.timeWindowsJson.present
          ? data.timeWindowsJson.value
          : this.timeWindowsJson,
      effectiveStartDate: data.effectiveStartDate.present
          ? data.effectiveStartDate.value
          : this.effectiveStartDate,
      effectiveEndDate: data.effectiveEndDate.present
          ? data.effectiveEndDate.value
          : this.effectiveEndDate,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WorkCodeLegendRow(')
          ..write('id: $id, ')
          ..write('employer: $employer, ')
          ..write('code: $code, ')
          ..write('meaning: $meaning, ')
          ..write('startMinute: $startMinute, ')
          ..write('endMinute: $endMinute, ')
          ..write('flightIdsJson: $flightIdsJson, ')
          ..write('timeWindowsJson: $timeWindowsJson, ')
          ..write('effectiveStartDate: $effectiveStartDate, ')
          ..write('effectiveEndDate: $effectiveEndDate')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    employer,
    code,
    meaning,
    startMinute,
    endMinute,
    flightIdsJson,
    timeWindowsJson,
    effectiveStartDate,
    effectiveEndDate,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WorkCodeLegendRow &&
          other.id == this.id &&
          other.employer == this.employer &&
          other.code == this.code &&
          other.meaning == this.meaning &&
          other.startMinute == this.startMinute &&
          other.endMinute == this.endMinute &&
          other.flightIdsJson == this.flightIdsJson &&
          other.timeWindowsJson == this.timeWindowsJson &&
          other.effectiveStartDate == this.effectiveStartDate &&
          other.effectiveEndDate == this.effectiveEndDate);
}

class WorkCodeLegendRowsCompanion extends UpdateCompanion<WorkCodeLegendRow> {
  final Value<String> id;
  final Value<String> employer;
  final Value<String> code;
  final Value<String> meaning;
  final Value<int?> startMinute;
  final Value<int?> endMinute;
  final Value<String> flightIdsJson;
  final Value<String> timeWindowsJson;
  final Value<String?> effectiveStartDate;
  final Value<String?> effectiveEndDate;
  final Value<int> rowid;
  const WorkCodeLegendRowsCompanion({
    this.id = const Value.absent(),
    this.employer = const Value.absent(),
    this.code = const Value.absent(),
    this.meaning = const Value.absent(),
    this.startMinute = const Value.absent(),
    this.endMinute = const Value.absent(),
    this.flightIdsJson = const Value.absent(),
    this.timeWindowsJson = const Value.absent(),
    this.effectiveStartDate = const Value.absent(),
    this.effectiveEndDate = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WorkCodeLegendRowsCompanion.insert({
    required String id,
    required String employer,
    required String code,
    required String meaning,
    this.startMinute = const Value.absent(),
    this.endMinute = const Value.absent(),
    this.flightIdsJson = const Value.absent(),
    this.timeWindowsJson = const Value.absent(),
    this.effectiveStartDate = const Value.absent(),
    this.effectiveEndDate = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       employer = Value(employer),
       code = Value(code),
       meaning = Value(meaning);
  static Insertable<WorkCodeLegendRow> custom({
    Expression<String>? id,
    Expression<String>? employer,
    Expression<String>? code,
    Expression<String>? meaning,
    Expression<int>? startMinute,
    Expression<int>? endMinute,
    Expression<String>? flightIdsJson,
    Expression<String>? timeWindowsJson,
    Expression<String>? effectiveStartDate,
    Expression<String>? effectiveEndDate,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (employer != null) 'employer': employer,
      if (code != null) 'code': code,
      if (meaning != null) 'meaning': meaning,
      if (startMinute != null) 'start_minute': startMinute,
      if (endMinute != null) 'end_minute': endMinute,
      if (flightIdsJson != null) 'flight_ids_json': flightIdsJson,
      if (timeWindowsJson != null) 'time_windows_json': timeWindowsJson,
      if (effectiveStartDate != null)
        'effective_start_date': effectiveStartDate,
      if (effectiveEndDate != null) 'effective_end_date': effectiveEndDate,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WorkCodeLegendRowsCompanion copyWith({
    Value<String>? id,
    Value<String>? employer,
    Value<String>? code,
    Value<String>? meaning,
    Value<int?>? startMinute,
    Value<int?>? endMinute,
    Value<String>? flightIdsJson,
    Value<String>? timeWindowsJson,
    Value<String?>? effectiveStartDate,
    Value<String?>? effectiveEndDate,
    Value<int>? rowid,
  }) {
    return WorkCodeLegendRowsCompanion(
      id: id ?? this.id,
      employer: employer ?? this.employer,
      code: code ?? this.code,
      meaning: meaning ?? this.meaning,
      startMinute: startMinute ?? this.startMinute,
      endMinute: endMinute ?? this.endMinute,
      flightIdsJson: flightIdsJson ?? this.flightIdsJson,
      timeWindowsJson: timeWindowsJson ?? this.timeWindowsJson,
      effectiveStartDate: effectiveStartDate ?? this.effectiveStartDate,
      effectiveEndDate: effectiveEndDate ?? this.effectiveEndDate,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (employer.present) {
      map['employer'] = Variable<String>(employer.value);
    }
    if (code.present) {
      map['code'] = Variable<String>(code.value);
    }
    if (meaning.present) {
      map['meaning'] = Variable<String>(meaning.value);
    }
    if (startMinute.present) {
      map['start_minute'] = Variable<int>(startMinute.value);
    }
    if (endMinute.present) {
      map['end_minute'] = Variable<int>(endMinute.value);
    }
    if (flightIdsJson.present) {
      map['flight_ids_json'] = Variable<String>(flightIdsJson.value);
    }
    if (timeWindowsJson.present) {
      map['time_windows_json'] = Variable<String>(timeWindowsJson.value);
    }
    if (effectiveStartDate.present) {
      map['effective_start_date'] = Variable<String>(effectiveStartDate.value);
    }
    if (effectiveEndDate.present) {
      map['effective_end_date'] = Variable<String>(effectiveEndDate.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WorkCodeLegendRowsCompanion(')
          ..write('id: $id, ')
          ..write('employer: $employer, ')
          ..write('code: $code, ')
          ..write('meaning: $meaning, ')
          ..write('startMinute: $startMinute, ')
          ..write('endMinute: $endMinute, ')
          ..write('flightIdsJson: $flightIdsJson, ')
          ..write('timeWindowsJson: $timeWindowsJson, ')
          ..write('effectiveStartDate: $effectiveStartDate, ')
          ..write('effectiveEndDate: $effectiveEndDate, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ScheduleImportHistoryRowsTable extends ScheduleImportHistoryRows
    with TableInfo<$ScheduleImportHistoryRowsTable, ScheduleImportHistoryRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ScheduleImportHistoryRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _sourceTypeMeta = const VerificationMeta(
    'sourceType',
  );
  @override
  late final GeneratedColumn<String> sourceType = GeneratedColumn<String>(
    'source_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _importedAtMeta = const VerificationMeta(
    'importedAt',
  );
  @override
  late final GeneratedColumn<String> importedAt = GeneratedColumn<String>(
    'imported_at',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _parserVersionMeta = const VerificationMeta(
    'parserVersion',
  );
  @override
  late final GeneratedColumn<String> parserVersion = GeneratedColumn<String>(
    'parser_version',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _proposedCountMeta = const VerificationMeta(
    'proposedCount',
  );
  @override
  late final GeneratedColumn<int> proposedCount = GeneratedColumn<int>(
    'proposed_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _acceptedCountMeta = const VerificationMeta(
    'acceptedCount',
  );
  @override
  late final GeneratedColumn<int> acceptedCount = GeneratedColumn<int>(
    'accepted_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _rejectedCountMeta = const VerificationMeta(
    'rejectedCount',
  );
  @override
  late final GeneratedColumn<int> rejectedCount = GeneratedColumn<int>(
    'rejected_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _skippedCountMeta = const VerificationMeta(
    'skippedCount',
  );
  @override
  late final GeneratedColumn<int> skippedCount = GeneratedColumn<int>(
    'skipped_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _warningsCountMeta = const VerificationMeta(
    'warningsCount',
  );
  @override
  late final GeneratedColumn<int> warningsCount = GeneratedColumn<int>(
    'warnings_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    sourceType,
    importedAt,
    parserVersion,
    proposedCount,
    acceptedCount,
    rejectedCount,
    skippedCount,
    warningsCount,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'schedule_import_history_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<ScheduleImportHistoryRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('source_type')) {
      context.handle(
        _sourceTypeMeta,
        sourceType.isAcceptableOrUnknown(data['source_type']!, _sourceTypeMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceTypeMeta);
    }
    if (data.containsKey('imported_at')) {
      context.handle(
        _importedAtMeta,
        importedAt.isAcceptableOrUnknown(data['imported_at']!, _importedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_importedAtMeta);
    }
    if (data.containsKey('parser_version')) {
      context.handle(
        _parserVersionMeta,
        parserVersion.isAcceptableOrUnknown(
          data['parser_version']!,
          _parserVersionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_parserVersionMeta);
    }
    if (data.containsKey('proposed_count')) {
      context.handle(
        _proposedCountMeta,
        proposedCount.isAcceptableOrUnknown(
          data['proposed_count']!,
          _proposedCountMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_proposedCountMeta);
    }
    if (data.containsKey('accepted_count')) {
      context.handle(
        _acceptedCountMeta,
        acceptedCount.isAcceptableOrUnknown(
          data['accepted_count']!,
          _acceptedCountMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_acceptedCountMeta);
    }
    if (data.containsKey('rejected_count')) {
      context.handle(
        _rejectedCountMeta,
        rejectedCount.isAcceptableOrUnknown(
          data['rejected_count']!,
          _rejectedCountMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_rejectedCountMeta);
    }
    if (data.containsKey('skipped_count')) {
      context.handle(
        _skippedCountMeta,
        skippedCount.isAcceptableOrUnknown(
          data['skipped_count']!,
          _skippedCountMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_skippedCountMeta);
    }
    if (data.containsKey('warnings_count')) {
      context.handle(
        _warningsCountMeta,
        warningsCount.isAcceptableOrUnknown(
          data['warnings_count']!,
          _warningsCountMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_warningsCountMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ScheduleImportHistoryRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ScheduleImportHistoryRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      sourceType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_type'],
      )!,
      importedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}imported_at'],
      )!,
      parserVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}parser_version'],
      )!,
      proposedCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}proposed_count'],
      )!,
      acceptedCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}accepted_count'],
      )!,
      rejectedCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}rejected_count'],
      )!,
      skippedCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}skipped_count'],
      )!,
      warningsCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}warnings_count'],
      )!,
    );
  }

  @override
  $ScheduleImportHistoryRowsTable createAlias(String alias) {
    return $ScheduleImportHistoryRowsTable(attachedDatabase, alias);
  }
}

class ScheduleImportHistoryRow extends DataClass
    implements Insertable<ScheduleImportHistoryRow> {
  final int id;
  final String sourceType;
  final String importedAt;
  final String parserVersion;
  final int proposedCount;
  final int acceptedCount;
  final int rejectedCount;
  final int skippedCount;
  final int warningsCount;
  const ScheduleImportHistoryRow({
    required this.id,
    required this.sourceType,
    required this.importedAt,
    required this.parserVersion,
    required this.proposedCount,
    required this.acceptedCount,
    required this.rejectedCount,
    required this.skippedCount,
    required this.warningsCount,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['source_type'] = Variable<String>(sourceType);
    map['imported_at'] = Variable<String>(importedAt);
    map['parser_version'] = Variable<String>(parserVersion);
    map['proposed_count'] = Variable<int>(proposedCount);
    map['accepted_count'] = Variable<int>(acceptedCount);
    map['rejected_count'] = Variable<int>(rejectedCount);
    map['skipped_count'] = Variable<int>(skippedCount);
    map['warnings_count'] = Variable<int>(warningsCount);
    return map;
  }

  ScheduleImportHistoryRowsCompanion toCompanion(bool nullToAbsent) {
    return ScheduleImportHistoryRowsCompanion(
      id: Value(id),
      sourceType: Value(sourceType),
      importedAt: Value(importedAt),
      parserVersion: Value(parserVersion),
      proposedCount: Value(proposedCount),
      acceptedCount: Value(acceptedCount),
      rejectedCount: Value(rejectedCount),
      skippedCount: Value(skippedCount),
      warningsCount: Value(warningsCount),
    );
  }

  factory ScheduleImportHistoryRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ScheduleImportHistoryRow(
      id: serializer.fromJson<int>(json['id']),
      sourceType: serializer.fromJson<String>(json['sourceType']),
      importedAt: serializer.fromJson<String>(json['importedAt']),
      parserVersion: serializer.fromJson<String>(json['parserVersion']),
      proposedCount: serializer.fromJson<int>(json['proposedCount']),
      acceptedCount: serializer.fromJson<int>(json['acceptedCount']),
      rejectedCount: serializer.fromJson<int>(json['rejectedCount']),
      skippedCount: serializer.fromJson<int>(json['skippedCount']),
      warningsCount: serializer.fromJson<int>(json['warningsCount']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'sourceType': serializer.toJson<String>(sourceType),
      'importedAt': serializer.toJson<String>(importedAt),
      'parserVersion': serializer.toJson<String>(parserVersion),
      'proposedCount': serializer.toJson<int>(proposedCount),
      'acceptedCount': serializer.toJson<int>(acceptedCount),
      'rejectedCount': serializer.toJson<int>(rejectedCount),
      'skippedCount': serializer.toJson<int>(skippedCount),
      'warningsCount': serializer.toJson<int>(warningsCount),
    };
  }

  ScheduleImportHistoryRow copyWith({
    int? id,
    String? sourceType,
    String? importedAt,
    String? parserVersion,
    int? proposedCount,
    int? acceptedCount,
    int? rejectedCount,
    int? skippedCount,
    int? warningsCount,
  }) => ScheduleImportHistoryRow(
    id: id ?? this.id,
    sourceType: sourceType ?? this.sourceType,
    importedAt: importedAt ?? this.importedAt,
    parserVersion: parserVersion ?? this.parserVersion,
    proposedCount: proposedCount ?? this.proposedCount,
    acceptedCount: acceptedCount ?? this.acceptedCount,
    rejectedCount: rejectedCount ?? this.rejectedCount,
    skippedCount: skippedCount ?? this.skippedCount,
    warningsCount: warningsCount ?? this.warningsCount,
  );
  ScheduleImportHistoryRow copyWithCompanion(
    ScheduleImportHistoryRowsCompanion data,
  ) {
    return ScheduleImportHistoryRow(
      id: data.id.present ? data.id.value : this.id,
      sourceType: data.sourceType.present
          ? data.sourceType.value
          : this.sourceType,
      importedAt: data.importedAt.present
          ? data.importedAt.value
          : this.importedAt,
      parserVersion: data.parserVersion.present
          ? data.parserVersion.value
          : this.parserVersion,
      proposedCount: data.proposedCount.present
          ? data.proposedCount.value
          : this.proposedCount,
      acceptedCount: data.acceptedCount.present
          ? data.acceptedCount.value
          : this.acceptedCount,
      rejectedCount: data.rejectedCount.present
          ? data.rejectedCount.value
          : this.rejectedCount,
      skippedCount: data.skippedCount.present
          ? data.skippedCount.value
          : this.skippedCount,
      warningsCount: data.warningsCount.present
          ? data.warningsCount.value
          : this.warningsCount,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ScheduleImportHistoryRow(')
          ..write('id: $id, ')
          ..write('sourceType: $sourceType, ')
          ..write('importedAt: $importedAt, ')
          ..write('parserVersion: $parserVersion, ')
          ..write('proposedCount: $proposedCount, ')
          ..write('acceptedCount: $acceptedCount, ')
          ..write('rejectedCount: $rejectedCount, ')
          ..write('skippedCount: $skippedCount, ')
          ..write('warningsCount: $warningsCount')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    sourceType,
    importedAt,
    parserVersion,
    proposedCount,
    acceptedCount,
    rejectedCount,
    skippedCount,
    warningsCount,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ScheduleImportHistoryRow &&
          other.id == this.id &&
          other.sourceType == this.sourceType &&
          other.importedAt == this.importedAt &&
          other.parserVersion == this.parserVersion &&
          other.proposedCount == this.proposedCount &&
          other.acceptedCount == this.acceptedCount &&
          other.rejectedCount == this.rejectedCount &&
          other.skippedCount == this.skippedCount &&
          other.warningsCount == this.warningsCount);
}

class ScheduleImportHistoryRowsCompanion
    extends UpdateCompanion<ScheduleImportHistoryRow> {
  final Value<int> id;
  final Value<String> sourceType;
  final Value<String> importedAt;
  final Value<String> parserVersion;
  final Value<int> proposedCount;
  final Value<int> acceptedCount;
  final Value<int> rejectedCount;
  final Value<int> skippedCount;
  final Value<int> warningsCount;
  const ScheduleImportHistoryRowsCompanion({
    this.id = const Value.absent(),
    this.sourceType = const Value.absent(),
    this.importedAt = const Value.absent(),
    this.parserVersion = const Value.absent(),
    this.proposedCount = const Value.absent(),
    this.acceptedCount = const Value.absent(),
    this.rejectedCount = const Value.absent(),
    this.skippedCount = const Value.absent(),
    this.warningsCount = const Value.absent(),
  });
  ScheduleImportHistoryRowsCompanion.insert({
    this.id = const Value.absent(),
    required String sourceType,
    required String importedAt,
    required String parserVersion,
    required int proposedCount,
    required int acceptedCount,
    required int rejectedCount,
    required int skippedCount,
    required int warningsCount,
  }) : sourceType = Value(sourceType),
       importedAt = Value(importedAt),
       parserVersion = Value(parserVersion),
       proposedCount = Value(proposedCount),
       acceptedCount = Value(acceptedCount),
       rejectedCount = Value(rejectedCount),
       skippedCount = Value(skippedCount),
       warningsCount = Value(warningsCount);
  static Insertable<ScheduleImportHistoryRow> custom({
    Expression<int>? id,
    Expression<String>? sourceType,
    Expression<String>? importedAt,
    Expression<String>? parserVersion,
    Expression<int>? proposedCount,
    Expression<int>? acceptedCount,
    Expression<int>? rejectedCount,
    Expression<int>? skippedCount,
    Expression<int>? warningsCount,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (sourceType != null) 'source_type': sourceType,
      if (importedAt != null) 'imported_at': importedAt,
      if (parserVersion != null) 'parser_version': parserVersion,
      if (proposedCount != null) 'proposed_count': proposedCount,
      if (acceptedCount != null) 'accepted_count': acceptedCount,
      if (rejectedCount != null) 'rejected_count': rejectedCount,
      if (skippedCount != null) 'skipped_count': skippedCount,
      if (warningsCount != null) 'warnings_count': warningsCount,
    });
  }

  ScheduleImportHistoryRowsCompanion copyWith({
    Value<int>? id,
    Value<String>? sourceType,
    Value<String>? importedAt,
    Value<String>? parserVersion,
    Value<int>? proposedCount,
    Value<int>? acceptedCount,
    Value<int>? rejectedCount,
    Value<int>? skippedCount,
    Value<int>? warningsCount,
  }) {
    return ScheduleImportHistoryRowsCompanion(
      id: id ?? this.id,
      sourceType: sourceType ?? this.sourceType,
      importedAt: importedAt ?? this.importedAt,
      parserVersion: parserVersion ?? this.parserVersion,
      proposedCount: proposedCount ?? this.proposedCount,
      acceptedCount: acceptedCount ?? this.acceptedCount,
      rejectedCount: rejectedCount ?? this.rejectedCount,
      skippedCount: skippedCount ?? this.skippedCount,
      warningsCount: warningsCount ?? this.warningsCount,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (sourceType.present) {
      map['source_type'] = Variable<String>(sourceType.value);
    }
    if (importedAt.present) {
      map['imported_at'] = Variable<String>(importedAt.value);
    }
    if (parserVersion.present) {
      map['parser_version'] = Variable<String>(parserVersion.value);
    }
    if (proposedCount.present) {
      map['proposed_count'] = Variable<int>(proposedCount.value);
    }
    if (acceptedCount.present) {
      map['accepted_count'] = Variable<int>(acceptedCount.value);
    }
    if (rejectedCount.present) {
      map['rejected_count'] = Variable<int>(rejectedCount.value);
    }
    if (skippedCount.present) {
      map['skipped_count'] = Variable<int>(skippedCount.value);
    }
    if (warningsCount.present) {
      map['warnings_count'] = Variable<int>(warningsCount.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ScheduleImportHistoryRowsCompanion(')
          ..write('id: $id, ')
          ..write('sourceType: $sourceType, ')
          ..write('importedAt: $importedAt, ')
          ..write('parserVersion: $parserVersion, ')
          ..write('proposedCount: $proposedCount, ')
          ..write('acceptedCount: $acceptedCount, ')
          ..write('rejectedCount: $rejectedCount, ')
          ..write('skippedCount: $skippedCount, ')
          ..write('warningsCount: $warningsCount')
          ..write(')'))
        .toString();
  }
}

class $SupervisorProfileRowsTable extends SupervisorProfileRows
    with TableInfo<$SupervisorProfileRowsTable, SupervisorProfileRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SupervisorProfileRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _phoneMeta = const VerificationMeta('phone');
  @override
  late final GeneratedColumn<String> phone = GeneratedColumn<String>(
    'phone',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _notesMeta = const VerificationMeta('notes');
  @override
  late final GeneratedColumn<String> notes = GeneratedColumn<String>(
    'notes',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [id, name, type, phone, notes];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'supervisor_profile_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<SupervisorProfileRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('phone')) {
      context.handle(
        _phoneMeta,
        phone.isAcceptableOrUnknown(data['phone']!, _phoneMeta),
      );
    }
    if (data.containsKey('notes')) {
      context.handle(
        _notesMeta,
        notes.isAcceptableOrUnknown(data['notes']!, _notesMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SupervisorProfileRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SupervisorProfileRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      phone: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}phone'],
      ),
      notes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notes'],
      ),
    );
  }

  @override
  $SupervisorProfileRowsTable createAlias(String alias) {
    return $SupervisorProfileRowsTable(attachedDatabase, alias);
  }
}

class SupervisorProfileRow extends DataClass
    implements Insertable<SupervisorProfileRow> {
  final String id;
  final String name;
  final String type;
  final String? phone;
  final String? notes;
  const SupervisorProfileRow({
    required this.id,
    required this.name,
    required this.type,
    this.phone,
    this.notes,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['type'] = Variable<String>(type);
    if (!nullToAbsent || phone != null) {
      map['phone'] = Variable<String>(phone);
    }
    if (!nullToAbsent || notes != null) {
      map['notes'] = Variable<String>(notes);
    }
    return map;
  }

  SupervisorProfileRowsCompanion toCompanion(bool nullToAbsent) {
    return SupervisorProfileRowsCompanion(
      id: Value(id),
      name: Value(name),
      type: Value(type),
      phone: phone == null && nullToAbsent
          ? const Value.absent()
          : Value(phone),
      notes: notes == null && nullToAbsent
          ? const Value.absent()
          : Value(notes),
    );
  }

  factory SupervisorProfileRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SupervisorProfileRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      type: serializer.fromJson<String>(json['type']),
      phone: serializer.fromJson<String?>(json['phone']),
      notes: serializer.fromJson<String?>(json['notes']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'type': serializer.toJson<String>(type),
      'phone': serializer.toJson<String?>(phone),
      'notes': serializer.toJson<String?>(notes),
    };
  }

  SupervisorProfileRow copyWith({
    String? id,
    String? name,
    String? type,
    Value<String?> phone = const Value.absent(),
    Value<String?> notes = const Value.absent(),
  }) => SupervisorProfileRow(
    id: id ?? this.id,
    name: name ?? this.name,
    type: type ?? this.type,
    phone: phone.present ? phone.value : this.phone,
    notes: notes.present ? notes.value : this.notes,
  );
  SupervisorProfileRow copyWithCompanion(SupervisorProfileRowsCompanion data) {
    return SupervisorProfileRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      type: data.type.present ? data.type.value : this.type,
      phone: data.phone.present ? data.phone.value : this.phone,
      notes: data.notes.present ? data.notes.value : this.notes,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SupervisorProfileRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('phone: $phone, ')
          ..write('notes: $notes')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, type, phone, notes);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SupervisorProfileRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.type == this.type &&
          other.phone == this.phone &&
          other.notes == this.notes);
}

class SupervisorProfileRowsCompanion
    extends UpdateCompanion<SupervisorProfileRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> type;
  final Value<String?> phone;
  final Value<String?> notes;
  final Value<int> rowid;
  const SupervisorProfileRowsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.type = const Value.absent(),
    this.phone = const Value.absent(),
    this.notes = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SupervisorProfileRowsCompanion.insert({
    required String id,
    required String name,
    required String type,
    this.phone = const Value.absent(),
    this.notes = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       type = Value(type);
  static Insertable<SupervisorProfileRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? type,
    Expression<String>? phone,
    Expression<String>? notes,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (type != null) 'type': type,
      if (phone != null) 'phone': phone,
      if (notes != null) 'notes': notes,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SupervisorProfileRowsCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? type,
    Value<String?>? phone,
    Value<String?>? notes,
    Value<int>? rowid,
  }) {
    return SupervisorProfileRowsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      phone: phone ?? this.phone,
      notes: notes ?? this.notes,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (phone.present) {
      map['phone'] = Variable<String>(phone.value);
    }
    if (notes.present) {
      map['notes'] = Variable<String>(notes.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SupervisorProfileRowsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('phone: $phone, ')
          ..write('notes: $notes, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WorkOvertimeRowsTable extends WorkOvertimeRows
    with TableInfo<$WorkOvertimeRowsTable, WorkOvertimeRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WorkOvertimeRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _shiftItemIdMeta = const VerificationMeta(
    'shiftItemId',
  );
  @override
  late final GeneratedColumn<String> shiftItemId = GeneratedColumn<String>(
    'shift_item_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES schedule_rows (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _occurrenceDateMeta = const VerificationMeta(
    'occurrenceDate',
  );
  @override
  late final GeneratedColumn<String> occurrenceDate = GeneratedColumn<String>(
    'occurrence_date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _minutesMeta = const VerificationMeta(
    'minutes',
  );
  @override
  late final GeneratedColumn<int> minutes = GeneratedColumn<int>(
    'minutes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _isCompletedMeta = const VerificationMeta(
    'isCompleted',
  );
  @override
  late final GeneratedColumn<bool> isCompleted = GeneratedColumn<bool>(
    'is_completed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_completed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _completedAtMeta = const VerificationMeta(
    'completedAt',
  );
  @override
  late final GeneratedColumn<String> completedAt = GeneratedColumn<String>(
    'completed_at',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _mealAllowanceReceivedMeta =
      const VerificationMeta('mealAllowanceReceived');
  @override
  late final GeneratedColumn<bool> mealAllowanceReceived =
      GeneratedColumn<bool>(
        'meal_allowance_received',
        aliasedName,
        false,
        type: DriftSqlType.bool,
        requiredDuringInsert: false,
        defaultConstraints: GeneratedColumn.constraintIsAlways(
          'CHECK ("meal_allowance_received" IN (0, 1))',
        ),
        defaultValue: const Constant(false),
      );
  static const VerificationMeta _doubleDayMeta = const VerificationMeta(
    'doubleDay',
  );
  @override
  late final GeneratedColumn<bool> doubleDay = GeneratedColumn<bool>(
    'double_day',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("double_day" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _actualWorkingTimesMeta =
      const VerificationMeta('actualWorkingTimes');
  @override
  late final GeneratedColumn<String> actualWorkingTimes =
      GeneratedColumn<String>(
        'actual_working_times',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _flightAssignmentMeta = const VerificationMeta(
    'flightAssignment',
  );
  @override
  late final GeneratedColumn<String> flightAssignment = GeneratedColumn<String>(
    'flight_assignment',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _supervisorNameMeta = const VerificationMeta(
    'supervisorName',
  );
  @override
  late final GeneratedColumn<String> supervisorName = GeneratedColumn<String>(
    'supervisor_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _submissionStatusMeta = const VerificationMeta(
    'submissionStatus',
  );
  @override
  late final GeneratedColumn<String> submissionStatus = GeneratedColumn<String>(
    'submission_status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('draft'),
  );
  static const VerificationMeta _notesMeta = const VerificationMeta('notes');
  @override
  late final GeneratedColumn<String> notes = GeneratedColumn<String>(
    'notes',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    shiftItemId,
    occurrenceDate,
    minutes,
    isCompleted,
    completedAt,
    mealAllowanceReceived,
    doubleDay,
    actualWorkingTimes,
    flightAssignment,
    supervisorName,
    submissionStatus,
    notes,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'work_overtime_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<WorkOvertimeRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('shift_item_id')) {
      context.handle(
        _shiftItemIdMeta,
        shiftItemId.isAcceptableOrUnknown(
          data['shift_item_id']!,
          _shiftItemIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_shiftItemIdMeta);
    }
    if (data.containsKey('occurrence_date')) {
      context.handle(
        _occurrenceDateMeta,
        occurrenceDate.isAcceptableOrUnknown(
          data['occurrence_date']!,
          _occurrenceDateMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_occurrenceDateMeta);
    }
    if (data.containsKey('minutes')) {
      context.handle(
        _minutesMeta,
        minutes.isAcceptableOrUnknown(data['minutes']!, _minutesMeta),
      );
    } else if (isInserting) {
      context.missing(_minutesMeta);
    }
    if (data.containsKey('is_completed')) {
      context.handle(
        _isCompletedMeta,
        isCompleted.isAcceptableOrUnknown(
          data['is_completed']!,
          _isCompletedMeta,
        ),
      );
    }
    if (data.containsKey('completed_at')) {
      context.handle(
        _completedAtMeta,
        completedAt.isAcceptableOrUnknown(
          data['completed_at']!,
          _completedAtMeta,
        ),
      );
    }
    if (data.containsKey('meal_allowance_received')) {
      context.handle(
        _mealAllowanceReceivedMeta,
        mealAllowanceReceived.isAcceptableOrUnknown(
          data['meal_allowance_received']!,
          _mealAllowanceReceivedMeta,
        ),
      );
    }
    if (data.containsKey('double_day')) {
      context.handle(
        _doubleDayMeta,
        doubleDay.isAcceptableOrUnknown(data['double_day']!, _doubleDayMeta),
      );
    }
    if (data.containsKey('actual_working_times')) {
      context.handle(
        _actualWorkingTimesMeta,
        actualWorkingTimes.isAcceptableOrUnknown(
          data['actual_working_times']!,
          _actualWorkingTimesMeta,
        ),
      );
    }
    if (data.containsKey('flight_assignment')) {
      context.handle(
        _flightAssignmentMeta,
        flightAssignment.isAcceptableOrUnknown(
          data['flight_assignment']!,
          _flightAssignmentMeta,
        ),
      );
    }
    if (data.containsKey('supervisor_name')) {
      context.handle(
        _supervisorNameMeta,
        supervisorName.isAcceptableOrUnknown(
          data['supervisor_name']!,
          _supervisorNameMeta,
        ),
      );
    }
    if (data.containsKey('submission_status')) {
      context.handle(
        _submissionStatusMeta,
        submissionStatus.isAcceptableOrUnknown(
          data['submission_status']!,
          _submissionStatusMeta,
        ),
      );
    }
    if (data.containsKey('notes')) {
      context.handle(
        _notesMeta,
        notes.isAcceptableOrUnknown(data['notes']!, _notesMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {shiftItemId, occurrenceDate};
  @override
  WorkOvertimeRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WorkOvertimeRow(
      shiftItemId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}shift_item_id'],
      )!,
      occurrenceDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}occurrence_date'],
      )!,
      minutes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}minutes'],
      )!,
      isCompleted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_completed'],
      )!,
      completedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}completed_at'],
      ),
      mealAllowanceReceived: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}meal_allowance_received'],
      )!,
      doubleDay: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}double_day'],
      )!,
      actualWorkingTimes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}actual_working_times'],
      ),
      flightAssignment: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}flight_assignment'],
      ),
      supervisorName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}supervisor_name'],
      ),
      submissionStatus: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}submission_status'],
      )!,
      notes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notes'],
      ),
    );
  }

  @override
  $WorkOvertimeRowsTable createAlias(String alias) {
    return $WorkOvertimeRowsTable(attachedDatabase, alias);
  }
}

class WorkOvertimeRow extends DataClass implements Insertable<WorkOvertimeRow> {
  final String shiftItemId;
  final String occurrenceDate;
  final int minutes;
  final bool isCompleted;
  final String? completedAt;
  final bool mealAllowanceReceived;
  final bool doubleDay;
  final String? actualWorkingTimes;
  final String? flightAssignment;
  final String? supervisorName;
  final String submissionStatus;
  final String? notes;
  const WorkOvertimeRow({
    required this.shiftItemId,
    required this.occurrenceDate,
    required this.minutes,
    required this.isCompleted,
    this.completedAt,
    required this.mealAllowanceReceived,
    required this.doubleDay,
    this.actualWorkingTimes,
    this.flightAssignment,
    this.supervisorName,
    required this.submissionStatus,
    this.notes,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['shift_item_id'] = Variable<String>(shiftItemId);
    map['occurrence_date'] = Variable<String>(occurrenceDate);
    map['minutes'] = Variable<int>(minutes);
    map['is_completed'] = Variable<bool>(isCompleted);
    if (!nullToAbsent || completedAt != null) {
      map['completed_at'] = Variable<String>(completedAt);
    }
    map['meal_allowance_received'] = Variable<bool>(mealAllowanceReceived);
    map['double_day'] = Variable<bool>(doubleDay);
    if (!nullToAbsent || actualWorkingTimes != null) {
      map['actual_working_times'] = Variable<String>(actualWorkingTimes);
    }
    if (!nullToAbsent || flightAssignment != null) {
      map['flight_assignment'] = Variable<String>(flightAssignment);
    }
    if (!nullToAbsent || supervisorName != null) {
      map['supervisor_name'] = Variable<String>(supervisorName);
    }
    map['submission_status'] = Variable<String>(submissionStatus);
    if (!nullToAbsent || notes != null) {
      map['notes'] = Variable<String>(notes);
    }
    return map;
  }

  WorkOvertimeRowsCompanion toCompanion(bool nullToAbsent) {
    return WorkOvertimeRowsCompanion(
      shiftItemId: Value(shiftItemId),
      occurrenceDate: Value(occurrenceDate),
      minutes: Value(minutes),
      isCompleted: Value(isCompleted),
      completedAt: completedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(completedAt),
      mealAllowanceReceived: Value(mealAllowanceReceived),
      doubleDay: Value(doubleDay),
      actualWorkingTimes: actualWorkingTimes == null && nullToAbsent
          ? const Value.absent()
          : Value(actualWorkingTimes),
      flightAssignment: flightAssignment == null && nullToAbsent
          ? const Value.absent()
          : Value(flightAssignment),
      supervisorName: supervisorName == null && nullToAbsent
          ? const Value.absent()
          : Value(supervisorName),
      submissionStatus: Value(submissionStatus),
      notes: notes == null && nullToAbsent
          ? const Value.absent()
          : Value(notes),
    );
  }

  factory WorkOvertimeRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WorkOvertimeRow(
      shiftItemId: serializer.fromJson<String>(json['shiftItemId']),
      occurrenceDate: serializer.fromJson<String>(json['occurrenceDate']),
      minutes: serializer.fromJson<int>(json['minutes']),
      isCompleted: serializer.fromJson<bool>(json['isCompleted']),
      completedAt: serializer.fromJson<String?>(json['completedAt']),
      mealAllowanceReceived: serializer.fromJson<bool>(
        json['mealAllowanceReceived'],
      ),
      doubleDay: serializer.fromJson<bool>(json['doubleDay']),
      actualWorkingTimes: serializer.fromJson<String?>(
        json['actualWorkingTimes'],
      ),
      flightAssignment: serializer.fromJson<String?>(json['flightAssignment']),
      supervisorName: serializer.fromJson<String?>(json['supervisorName']),
      submissionStatus: serializer.fromJson<String>(json['submissionStatus']),
      notes: serializer.fromJson<String?>(json['notes']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'shiftItemId': serializer.toJson<String>(shiftItemId),
      'occurrenceDate': serializer.toJson<String>(occurrenceDate),
      'minutes': serializer.toJson<int>(minutes),
      'isCompleted': serializer.toJson<bool>(isCompleted),
      'completedAt': serializer.toJson<String?>(completedAt),
      'mealAllowanceReceived': serializer.toJson<bool>(mealAllowanceReceived),
      'doubleDay': serializer.toJson<bool>(doubleDay),
      'actualWorkingTimes': serializer.toJson<String?>(actualWorkingTimes),
      'flightAssignment': serializer.toJson<String?>(flightAssignment),
      'supervisorName': serializer.toJson<String?>(supervisorName),
      'submissionStatus': serializer.toJson<String>(submissionStatus),
      'notes': serializer.toJson<String?>(notes),
    };
  }

  WorkOvertimeRow copyWith({
    String? shiftItemId,
    String? occurrenceDate,
    int? minutes,
    bool? isCompleted,
    Value<String?> completedAt = const Value.absent(),
    bool? mealAllowanceReceived,
    bool? doubleDay,
    Value<String?> actualWorkingTimes = const Value.absent(),
    Value<String?> flightAssignment = const Value.absent(),
    Value<String?> supervisorName = const Value.absent(),
    String? submissionStatus,
    Value<String?> notes = const Value.absent(),
  }) => WorkOvertimeRow(
    shiftItemId: shiftItemId ?? this.shiftItemId,
    occurrenceDate: occurrenceDate ?? this.occurrenceDate,
    minutes: minutes ?? this.minutes,
    isCompleted: isCompleted ?? this.isCompleted,
    completedAt: completedAt.present ? completedAt.value : this.completedAt,
    mealAllowanceReceived: mealAllowanceReceived ?? this.mealAllowanceReceived,
    doubleDay: doubleDay ?? this.doubleDay,
    actualWorkingTimes: actualWorkingTimes.present
        ? actualWorkingTimes.value
        : this.actualWorkingTimes,
    flightAssignment: flightAssignment.present
        ? flightAssignment.value
        : this.flightAssignment,
    supervisorName: supervisorName.present
        ? supervisorName.value
        : this.supervisorName,
    submissionStatus: submissionStatus ?? this.submissionStatus,
    notes: notes.present ? notes.value : this.notes,
  );
  WorkOvertimeRow copyWithCompanion(WorkOvertimeRowsCompanion data) {
    return WorkOvertimeRow(
      shiftItemId: data.shiftItemId.present
          ? data.shiftItemId.value
          : this.shiftItemId,
      occurrenceDate: data.occurrenceDate.present
          ? data.occurrenceDate.value
          : this.occurrenceDate,
      minutes: data.minutes.present ? data.minutes.value : this.minutes,
      isCompleted: data.isCompleted.present
          ? data.isCompleted.value
          : this.isCompleted,
      completedAt: data.completedAt.present
          ? data.completedAt.value
          : this.completedAt,
      mealAllowanceReceived: data.mealAllowanceReceived.present
          ? data.mealAllowanceReceived.value
          : this.mealAllowanceReceived,
      doubleDay: data.doubleDay.present ? data.doubleDay.value : this.doubleDay,
      actualWorkingTimes: data.actualWorkingTimes.present
          ? data.actualWorkingTimes.value
          : this.actualWorkingTimes,
      flightAssignment: data.flightAssignment.present
          ? data.flightAssignment.value
          : this.flightAssignment,
      supervisorName: data.supervisorName.present
          ? data.supervisorName.value
          : this.supervisorName,
      submissionStatus: data.submissionStatus.present
          ? data.submissionStatus.value
          : this.submissionStatus,
      notes: data.notes.present ? data.notes.value : this.notes,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WorkOvertimeRow(')
          ..write('shiftItemId: $shiftItemId, ')
          ..write('occurrenceDate: $occurrenceDate, ')
          ..write('minutes: $minutes, ')
          ..write('isCompleted: $isCompleted, ')
          ..write('completedAt: $completedAt, ')
          ..write('mealAllowanceReceived: $mealAllowanceReceived, ')
          ..write('doubleDay: $doubleDay, ')
          ..write('actualWorkingTimes: $actualWorkingTimes, ')
          ..write('flightAssignment: $flightAssignment, ')
          ..write('supervisorName: $supervisorName, ')
          ..write('submissionStatus: $submissionStatus, ')
          ..write('notes: $notes')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    shiftItemId,
    occurrenceDate,
    minutes,
    isCompleted,
    completedAt,
    mealAllowanceReceived,
    doubleDay,
    actualWorkingTimes,
    flightAssignment,
    supervisorName,
    submissionStatus,
    notes,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WorkOvertimeRow &&
          other.shiftItemId == this.shiftItemId &&
          other.occurrenceDate == this.occurrenceDate &&
          other.minutes == this.minutes &&
          other.isCompleted == this.isCompleted &&
          other.completedAt == this.completedAt &&
          other.mealAllowanceReceived == this.mealAllowanceReceived &&
          other.doubleDay == this.doubleDay &&
          other.actualWorkingTimes == this.actualWorkingTimes &&
          other.flightAssignment == this.flightAssignment &&
          other.supervisorName == this.supervisorName &&
          other.submissionStatus == this.submissionStatus &&
          other.notes == this.notes);
}

class WorkOvertimeRowsCompanion extends UpdateCompanion<WorkOvertimeRow> {
  final Value<String> shiftItemId;
  final Value<String> occurrenceDate;
  final Value<int> minutes;
  final Value<bool> isCompleted;
  final Value<String?> completedAt;
  final Value<bool> mealAllowanceReceived;
  final Value<bool> doubleDay;
  final Value<String?> actualWorkingTimes;
  final Value<String?> flightAssignment;
  final Value<String?> supervisorName;
  final Value<String> submissionStatus;
  final Value<String?> notes;
  final Value<int> rowid;
  const WorkOvertimeRowsCompanion({
    this.shiftItemId = const Value.absent(),
    this.occurrenceDate = const Value.absent(),
    this.minutes = const Value.absent(),
    this.isCompleted = const Value.absent(),
    this.completedAt = const Value.absent(),
    this.mealAllowanceReceived = const Value.absent(),
    this.doubleDay = const Value.absent(),
    this.actualWorkingTimes = const Value.absent(),
    this.flightAssignment = const Value.absent(),
    this.supervisorName = const Value.absent(),
    this.submissionStatus = const Value.absent(),
    this.notes = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WorkOvertimeRowsCompanion.insert({
    required String shiftItemId,
    required String occurrenceDate,
    required int minutes,
    this.isCompleted = const Value.absent(),
    this.completedAt = const Value.absent(),
    this.mealAllowanceReceived = const Value.absent(),
    this.doubleDay = const Value.absent(),
    this.actualWorkingTimes = const Value.absent(),
    this.flightAssignment = const Value.absent(),
    this.supervisorName = const Value.absent(),
    this.submissionStatus = const Value.absent(),
    this.notes = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : shiftItemId = Value(shiftItemId),
       occurrenceDate = Value(occurrenceDate),
       minutes = Value(minutes);
  static Insertable<WorkOvertimeRow> custom({
    Expression<String>? shiftItemId,
    Expression<String>? occurrenceDate,
    Expression<int>? minutes,
    Expression<bool>? isCompleted,
    Expression<String>? completedAt,
    Expression<bool>? mealAllowanceReceived,
    Expression<bool>? doubleDay,
    Expression<String>? actualWorkingTimes,
    Expression<String>? flightAssignment,
    Expression<String>? supervisorName,
    Expression<String>? submissionStatus,
    Expression<String>? notes,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (shiftItemId != null) 'shift_item_id': shiftItemId,
      if (occurrenceDate != null) 'occurrence_date': occurrenceDate,
      if (minutes != null) 'minutes': minutes,
      if (isCompleted != null) 'is_completed': isCompleted,
      if (completedAt != null) 'completed_at': completedAt,
      if (mealAllowanceReceived != null)
        'meal_allowance_received': mealAllowanceReceived,
      if (doubleDay != null) 'double_day': doubleDay,
      if (actualWorkingTimes != null)
        'actual_working_times': actualWorkingTimes,
      if (flightAssignment != null) 'flight_assignment': flightAssignment,
      if (supervisorName != null) 'supervisor_name': supervisorName,
      if (submissionStatus != null) 'submission_status': submissionStatus,
      if (notes != null) 'notes': notes,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WorkOvertimeRowsCompanion copyWith({
    Value<String>? shiftItemId,
    Value<String>? occurrenceDate,
    Value<int>? minutes,
    Value<bool>? isCompleted,
    Value<String?>? completedAt,
    Value<bool>? mealAllowanceReceived,
    Value<bool>? doubleDay,
    Value<String?>? actualWorkingTimes,
    Value<String?>? flightAssignment,
    Value<String?>? supervisorName,
    Value<String>? submissionStatus,
    Value<String?>? notes,
    Value<int>? rowid,
  }) {
    return WorkOvertimeRowsCompanion(
      shiftItemId: shiftItemId ?? this.shiftItemId,
      occurrenceDate: occurrenceDate ?? this.occurrenceDate,
      minutes: minutes ?? this.minutes,
      isCompleted: isCompleted ?? this.isCompleted,
      completedAt: completedAt ?? this.completedAt,
      mealAllowanceReceived:
          mealAllowanceReceived ?? this.mealAllowanceReceived,
      doubleDay: doubleDay ?? this.doubleDay,
      actualWorkingTimes: actualWorkingTimes ?? this.actualWorkingTimes,
      flightAssignment: flightAssignment ?? this.flightAssignment,
      supervisorName: supervisorName ?? this.supervisorName,
      submissionStatus: submissionStatus ?? this.submissionStatus,
      notes: notes ?? this.notes,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (shiftItemId.present) {
      map['shift_item_id'] = Variable<String>(shiftItemId.value);
    }
    if (occurrenceDate.present) {
      map['occurrence_date'] = Variable<String>(occurrenceDate.value);
    }
    if (minutes.present) {
      map['minutes'] = Variable<int>(minutes.value);
    }
    if (isCompleted.present) {
      map['is_completed'] = Variable<bool>(isCompleted.value);
    }
    if (completedAt.present) {
      map['completed_at'] = Variable<String>(completedAt.value);
    }
    if (mealAllowanceReceived.present) {
      map['meal_allowance_received'] = Variable<bool>(
        mealAllowanceReceived.value,
      );
    }
    if (doubleDay.present) {
      map['double_day'] = Variable<bool>(doubleDay.value);
    }
    if (actualWorkingTimes.present) {
      map['actual_working_times'] = Variable<String>(actualWorkingTimes.value);
    }
    if (flightAssignment.present) {
      map['flight_assignment'] = Variable<String>(flightAssignment.value);
    }
    if (supervisorName.present) {
      map['supervisor_name'] = Variable<String>(supervisorName.value);
    }
    if (submissionStatus.present) {
      map['submission_status'] = Variable<String>(submissionStatus.value);
    }
    if (notes.present) {
      map['notes'] = Variable<String>(notes.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WorkOvertimeRowsCompanion(')
          ..write('shiftItemId: $shiftItemId, ')
          ..write('occurrenceDate: $occurrenceDate, ')
          ..write('minutes: $minutes, ')
          ..write('isCompleted: $isCompleted, ')
          ..write('completedAt: $completedAt, ')
          ..write('mealAllowanceReceived: $mealAllowanceReceived, ')
          ..write('doubleDay: $doubleDay, ')
          ..write('actualWorkingTimes: $actualWorkingTimes, ')
          ..write('flightAssignment: $flightAssignment, ')
          ..write('supervisorName: $supervisorName, ')
          ..write('submissionStatus: $submissionStatus, ')
          ..write('notes: $notes, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WorkFinishTimeCorrectionRowsTable extends WorkFinishTimeCorrectionRows
    with
        TableInfo<
          $WorkFinishTimeCorrectionRowsTable,
          WorkFinishTimeCorrectionRow
        > {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WorkFinishTimeCorrectionRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _shiftItemIdMeta = const VerificationMeta(
    'shiftItemId',
  );
  @override
  late final GeneratedColumn<String> shiftItemId = GeneratedColumn<String>(
    'shift_item_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES schedule_rows (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _occurrenceDateMeta = const VerificationMeta(
    'occurrenceDate',
  );
  @override
  late final GeneratedColumn<String> occurrenceDate = GeneratedColumn<String>(
    'occurrence_date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _previousCompletedAtMeta =
      const VerificationMeta('previousCompletedAt');
  @override
  late final GeneratedColumn<String> previousCompletedAt =
      GeneratedColumn<String>(
        'previous_completed_at',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
      );
  static const VerificationMeta _correctedCompletedAtMeta =
      const VerificationMeta('correctedCompletedAt');
  @override
  late final GeneratedColumn<String> correctedCompletedAt =
      GeneratedColumn<String>(
        'corrected_completed_at',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
      );
  static const VerificationMeta _correctedAtMeta = const VerificationMeta(
    'correctedAt',
  );
  @override
  late final GeneratedColumn<String> correctedAt = GeneratedColumn<String>(
    'corrected_at',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    shiftItemId,
    occurrenceDate,
    previousCompletedAt,
    correctedCompletedAt,
    correctedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'work_finish_time_correction_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<WorkFinishTimeCorrectionRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('shift_item_id')) {
      context.handle(
        _shiftItemIdMeta,
        shiftItemId.isAcceptableOrUnknown(
          data['shift_item_id']!,
          _shiftItemIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_shiftItemIdMeta);
    }
    if (data.containsKey('occurrence_date')) {
      context.handle(
        _occurrenceDateMeta,
        occurrenceDate.isAcceptableOrUnknown(
          data['occurrence_date']!,
          _occurrenceDateMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_occurrenceDateMeta);
    }
    if (data.containsKey('previous_completed_at')) {
      context.handle(
        _previousCompletedAtMeta,
        previousCompletedAt.isAcceptableOrUnknown(
          data['previous_completed_at']!,
          _previousCompletedAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_previousCompletedAtMeta);
    }
    if (data.containsKey('corrected_completed_at')) {
      context.handle(
        _correctedCompletedAtMeta,
        correctedCompletedAt.isAcceptableOrUnknown(
          data['corrected_completed_at']!,
          _correctedCompletedAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_correctedCompletedAtMeta);
    }
    if (data.containsKey('corrected_at')) {
      context.handle(
        _correctedAtMeta,
        correctedAt.isAcceptableOrUnknown(
          data['corrected_at']!,
          _correctedAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_correctedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  WorkFinishTimeCorrectionRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WorkFinishTimeCorrectionRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      shiftItemId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}shift_item_id'],
      )!,
      occurrenceDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}occurrence_date'],
      )!,
      previousCompletedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}previous_completed_at'],
      )!,
      correctedCompletedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}corrected_completed_at'],
      )!,
      correctedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}corrected_at'],
      )!,
    );
  }

  @override
  $WorkFinishTimeCorrectionRowsTable createAlias(String alias) {
    return $WorkFinishTimeCorrectionRowsTable(attachedDatabase, alias);
  }
}

class WorkFinishTimeCorrectionRow extends DataClass
    implements Insertable<WorkFinishTimeCorrectionRow> {
  final String id;
  final String shiftItemId;
  final String occurrenceDate;
  final String previousCompletedAt;
  final String correctedCompletedAt;
  final String correctedAt;
  const WorkFinishTimeCorrectionRow({
    required this.id,
    required this.shiftItemId,
    required this.occurrenceDate,
    required this.previousCompletedAt,
    required this.correctedCompletedAt,
    required this.correctedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['shift_item_id'] = Variable<String>(shiftItemId);
    map['occurrence_date'] = Variable<String>(occurrenceDate);
    map['previous_completed_at'] = Variable<String>(previousCompletedAt);
    map['corrected_completed_at'] = Variable<String>(correctedCompletedAt);
    map['corrected_at'] = Variable<String>(correctedAt);
    return map;
  }

  WorkFinishTimeCorrectionRowsCompanion toCompanion(bool nullToAbsent) {
    return WorkFinishTimeCorrectionRowsCompanion(
      id: Value(id),
      shiftItemId: Value(shiftItemId),
      occurrenceDate: Value(occurrenceDate),
      previousCompletedAt: Value(previousCompletedAt),
      correctedCompletedAt: Value(correctedCompletedAt),
      correctedAt: Value(correctedAt),
    );
  }

  factory WorkFinishTimeCorrectionRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WorkFinishTimeCorrectionRow(
      id: serializer.fromJson<String>(json['id']),
      shiftItemId: serializer.fromJson<String>(json['shiftItemId']),
      occurrenceDate: serializer.fromJson<String>(json['occurrenceDate']),
      previousCompletedAt: serializer.fromJson<String>(
        json['previousCompletedAt'],
      ),
      correctedCompletedAt: serializer.fromJson<String>(
        json['correctedCompletedAt'],
      ),
      correctedAt: serializer.fromJson<String>(json['correctedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'shiftItemId': serializer.toJson<String>(shiftItemId),
      'occurrenceDate': serializer.toJson<String>(occurrenceDate),
      'previousCompletedAt': serializer.toJson<String>(previousCompletedAt),
      'correctedCompletedAt': serializer.toJson<String>(correctedCompletedAt),
      'correctedAt': serializer.toJson<String>(correctedAt),
    };
  }

  WorkFinishTimeCorrectionRow copyWith({
    String? id,
    String? shiftItemId,
    String? occurrenceDate,
    String? previousCompletedAt,
    String? correctedCompletedAt,
    String? correctedAt,
  }) => WorkFinishTimeCorrectionRow(
    id: id ?? this.id,
    shiftItemId: shiftItemId ?? this.shiftItemId,
    occurrenceDate: occurrenceDate ?? this.occurrenceDate,
    previousCompletedAt: previousCompletedAt ?? this.previousCompletedAt,
    correctedCompletedAt: correctedCompletedAt ?? this.correctedCompletedAt,
    correctedAt: correctedAt ?? this.correctedAt,
  );
  WorkFinishTimeCorrectionRow copyWithCompanion(
    WorkFinishTimeCorrectionRowsCompanion data,
  ) {
    return WorkFinishTimeCorrectionRow(
      id: data.id.present ? data.id.value : this.id,
      shiftItemId: data.shiftItemId.present
          ? data.shiftItemId.value
          : this.shiftItemId,
      occurrenceDate: data.occurrenceDate.present
          ? data.occurrenceDate.value
          : this.occurrenceDate,
      previousCompletedAt: data.previousCompletedAt.present
          ? data.previousCompletedAt.value
          : this.previousCompletedAt,
      correctedCompletedAt: data.correctedCompletedAt.present
          ? data.correctedCompletedAt.value
          : this.correctedCompletedAt,
      correctedAt: data.correctedAt.present
          ? data.correctedAt.value
          : this.correctedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WorkFinishTimeCorrectionRow(')
          ..write('id: $id, ')
          ..write('shiftItemId: $shiftItemId, ')
          ..write('occurrenceDate: $occurrenceDate, ')
          ..write('previousCompletedAt: $previousCompletedAt, ')
          ..write('correctedCompletedAt: $correctedCompletedAt, ')
          ..write('correctedAt: $correctedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    shiftItemId,
    occurrenceDate,
    previousCompletedAt,
    correctedCompletedAt,
    correctedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WorkFinishTimeCorrectionRow &&
          other.id == this.id &&
          other.shiftItemId == this.shiftItemId &&
          other.occurrenceDate == this.occurrenceDate &&
          other.previousCompletedAt == this.previousCompletedAt &&
          other.correctedCompletedAt == this.correctedCompletedAt &&
          other.correctedAt == this.correctedAt);
}

class WorkFinishTimeCorrectionRowsCompanion
    extends UpdateCompanion<WorkFinishTimeCorrectionRow> {
  final Value<String> id;
  final Value<String> shiftItemId;
  final Value<String> occurrenceDate;
  final Value<String> previousCompletedAt;
  final Value<String> correctedCompletedAt;
  final Value<String> correctedAt;
  final Value<int> rowid;
  const WorkFinishTimeCorrectionRowsCompanion({
    this.id = const Value.absent(),
    this.shiftItemId = const Value.absent(),
    this.occurrenceDate = const Value.absent(),
    this.previousCompletedAt = const Value.absent(),
    this.correctedCompletedAt = const Value.absent(),
    this.correctedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WorkFinishTimeCorrectionRowsCompanion.insert({
    required String id,
    required String shiftItemId,
    required String occurrenceDate,
    required String previousCompletedAt,
    required String correctedCompletedAt,
    required String correctedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       shiftItemId = Value(shiftItemId),
       occurrenceDate = Value(occurrenceDate),
       previousCompletedAt = Value(previousCompletedAt),
       correctedCompletedAt = Value(correctedCompletedAt),
       correctedAt = Value(correctedAt);
  static Insertable<WorkFinishTimeCorrectionRow> custom({
    Expression<String>? id,
    Expression<String>? shiftItemId,
    Expression<String>? occurrenceDate,
    Expression<String>? previousCompletedAt,
    Expression<String>? correctedCompletedAt,
    Expression<String>? correctedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (shiftItemId != null) 'shift_item_id': shiftItemId,
      if (occurrenceDate != null) 'occurrence_date': occurrenceDate,
      if (previousCompletedAt != null)
        'previous_completed_at': previousCompletedAt,
      if (correctedCompletedAt != null)
        'corrected_completed_at': correctedCompletedAt,
      if (correctedAt != null) 'corrected_at': correctedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WorkFinishTimeCorrectionRowsCompanion copyWith({
    Value<String>? id,
    Value<String>? shiftItemId,
    Value<String>? occurrenceDate,
    Value<String>? previousCompletedAt,
    Value<String>? correctedCompletedAt,
    Value<String>? correctedAt,
    Value<int>? rowid,
  }) {
    return WorkFinishTimeCorrectionRowsCompanion(
      id: id ?? this.id,
      shiftItemId: shiftItemId ?? this.shiftItemId,
      occurrenceDate: occurrenceDate ?? this.occurrenceDate,
      previousCompletedAt: previousCompletedAt ?? this.previousCompletedAt,
      correctedCompletedAt: correctedCompletedAt ?? this.correctedCompletedAt,
      correctedAt: correctedAt ?? this.correctedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (shiftItemId.present) {
      map['shift_item_id'] = Variable<String>(shiftItemId.value);
    }
    if (occurrenceDate.present) {
      map['occurrence_date'] = Variable<String>(occurrenceDate.value);
    }
    if (previousCompletedAt.present) {
      map['previous_completed_at'] = Variable<String>(
        previousCompletedAt.value,
      );
    }
    if (correctedCompletedAt.present) {
      map['corrected_completed_at'] = Variable<String>(
        correctedCompletedAt.value,
      );
    }
    if (correctedAt.present) {
      map['corrected_at'] = Variable<String>(correctedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WorkFinishTimeCorrectionRowsCompanion(')
          ..write('id: $id, ')
          ..write('shiftItemId: $shiftItemId, ')
          ..write('occurrenceDate: $occurrenceDate, ')
          ..write('previousCompletedAt: $previousCompletedAt, ')
          ..write('correctedCompletedAt: $correctedCompletedAt, ')
          ..write('correctedAt: $correctedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WorkOccurrenceCoworkerRowsTable extends WorkOccurrenceCoworkerRows
    with
        TableInfo<$WorkOccurrenceCoworkerRowsTable, WorkOccurrenceCoworkerRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WorkOccurrenceCoworkerRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _shiftItemIdMeta = const VerificationMeta(
    'shiftItemId',
  );
  @override
  late final GeneratedColumn<String> shiftItemId = GeneratedColumn<String>(
    'shift_item_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES schedule_rows (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _occurrenceDateMeta = const VerificationMeta(
    'occurrenceDate',
  );
  @override
  late final GeneratedColumn<String> occurrenceDate = GeneratedColumn<String>(
    'occurrence_date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _rosterCodeMeta = const VerificationMeta(
    'rosterCode',
  );
  @override
  late final GeneratedColumn<String> rosterCode = GeneratedColumn<String>(
    'roster_code',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _employerNameMeta = const VerificationMeta(
    'employerName',
  );
  @override
  late final GeneratedColumn<String> employerName = GeneratedColumn<String>(
    'employer_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _coworkersJsonMeta = const VerificationMeta(
    'coworkersJson',
  );
  @override
  late final GeneratedColumn<String> coworkersJson = GeneratedColumn<String>(
    'coworkers_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    shiftItemId,
    occurrenceDate,
    rosterCode,
    employerName,
    coworkersJson,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'work_occurrence_coworker_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<WorkOccurrenceCoworkerRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('shift_item_id')) {
      context.handle(
        _shiftItemIdMeta,
        shiftItemId.isAcceptableOrUnknown(
          data['shift_item_id']!,
          _shiftItemIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_shiftItemIdMeta);
    }
    if (data.containsKey('occurrence_date')) {
      context.handle(
        _occurrenceDateMeta,
        occurrenceDate.isAcceptableOrUnknown(
          data['occurrence_date']!,
          _occurrenceDateMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_occurrenceDateMeta);
    }
    if (data.containsKey('roster_code')) {
      context.handle(
        _rosterCodeMeta,
        rosterCode.isAcceptableOrUnknown(data['roster_code']!, _rosterCodeMeta),
      );
    } else if (isInserting) {
      context.missing(_rosterCodeMeta);
    }
    if (data.containsKey('employer_name')) {
      context.handle(
        _employerNameMeta,
        employerName.isAcceptableOrUnknown(
          data['employer_name']!,
          _employerNameMeta,
        ),
      );
    }
    if (data.containsKey('coworkers_json')) {
      context.handle(
        _coworkersJsonMeta,
        coworkersJson.isAcceptableOrUnknown(
          data['coworkers_json']!,
          _coworkersJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_coworkersJsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {shiftItemId, occurrenceDate};
  @override
  WorkOccurrenceCoworkerRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WorkOccurrenceCoworkerRow(
      shiftItemId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}shift_item_id'],
      )!,
      occurrenceDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}occurrence_date'],
      )!,
      rosterCode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}roster_code'],
      )!,
      employerName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}employer_name'],
      ),
      coworkersJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}coworkers_json'],
      )!,
    );
  }

  @override
  $WorkOccurrenceCoworkerRowsTable createAlias(String alias) {
    return $WorkOccurrenceCoworkerRowsTable(attachedDatabase, alias);
  }
}

class WorkOccurrenceCoworkerRow extends DataClass
    implements Insertable<WorkOccurrenceCoworkerRow> {
  final String shiftItemId;
  final String occurrenceDate;
  final String rosterCode;
  final String? employerName;
  final String coworkersJson;
  const WorkOccurrenceCoworkerRow({
    required this.shiftItemId,
    required this.occurrenceDate,
    required this.rosterCode,
    this.employerName,
    required this.coworkersJson,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['shift_item_id'] = Variable<String>(shiftItemId);
    map['occurrence_date'] = Variable<String>(occurrenceDate);
    map['roster_code'] = Variable<String>(rosterCode);
    if (!nullToAbsent || employerName != null) {
      map['employer_name'] = Variable<String>(employerName);
    }
    map['coworkers_json'] = Variable<String>(coworkersJson);
    return map;
  }

  WorkOccurrenceCoworkerRowsCompanion toCompanion(bool nullToAbsent) {
    return WorkOccurrenceCoworkerRowsCompanion(
      shiftItemId: Value(shiftItemId),
      occurrenceDate: Value(occurrenceDate),
      rosterCode: Value(rosterCode),
      employerName: employerName == null && nullToAbsent
          ? const Value.absent()
          : Value(employerName),
      coworkersJson: Value(coworkersJson),
    );
  }

  factory WorkOccurrenceCoworkerRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WorkOccurrenceCoworkerRow(
      shiftItemId: serializer.fromJson<String>(json['shiftItemId']),
      occurrenceDate: serializer.fromJson<String>(json['occurrenceDate']),
      rosterCode: serializer.fromJson<String>(json['rosterCode']),
      employerName: serializer.fromJson<String?>(json['employerName']),
      coworkersJson: serializer.fromJson<String>(json['coworkersJson']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'shiftItemId': serializer.toJson<String>(shiftItemId),
      'occurrenceDate': serializer.toJson<String>(occurrenceDate),
      'rosterCode': serializer.toJson<String>(rosterCode),
      'employerName': serializer.toJson<String?>(employerName),
      'coworkersJson': serializer.toJson<String>(coworkersJson),
    };
  }

  WorkOccurrenceCoworkerRow copyWith({
    String? shiftItemId,
    String? occurrenceDate,
    String? rosterCode,
    Value<String?> employerName = const Value.absent(),
    String? coworkersJson,
  }) => WorkOccurrenceCoworkerRow(
    shiftItemId: shiftItemId ?? this.shiftItemId,
    occurrenceDate: occurrenceDate ?? this.occurrenceDate,
    rosterCode: rosterCode ?? this.rosterCode,
    employerName: employerName.present ? employerName.value : this.employerName,
    coworkersJson: coworkersJson ?? this.coworkersJson,
  );
  WorkOccurrenceCoworkerRow copyWithCompanion(
    WorkOccurrenceCoworkerRowsCompanion data,
  ) {
    return WorkOccurrenceCoworkerRow(
      shiftItemId: data.shiftItemId.present
          ? data.shiftItemId.value
          : this.shiftItemId,
      occurrenceDate: data.occurrenceDate.present
          ? data.occurrenceDate.value
          : this.occurrenceDate,
      rosterCode: data.rosterCode.present
          ? data.rosterCode.value
          : this.rosterCode,
      employerName: data.employerName.present
          ? data.employerName.value
          : this.employerName,
      coworkersJson: data.coworkersJson.present
          ? data.coworkersJson.value
          : this.coworkersJson,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WorkOccurrenceCoworkerRow(')
          ..write('shiftItemId: $shiftItemId, ')
          ..write('occurrenceDate: $occurrenceDate, ')
          ..write('rosterCode: $rosterCode, ')
          ..write('employerName: $employerName, ')
          ..write('coworkersJson: $coworkersJson')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    shiftItemId,
    occurrenceDate,
    rosterCode,
    employerName,
    coworkersJson,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WorkOccurrenceCoworkerRow &&
          other.shiftItemId == this.shiftItemId &&
          other.occurrenceDate == this.occurrenceDate &&
          other.rosterCode == this.rosterCode &&
          other.employerName == this.employerName &&
          other.coworkersJson == this.coworkersJson);
}

class WorkOccurrenceCoworkerRowsCompanion
    extends UpdateCompanion<WorkOccurrenceCoworkerRow> {
  final Value<String> shiftItemId;
  final Value<String> occurrenceDate;
  final Value<String> rosterCode;
  final Value<String?> employerName;
  final Value<String> coworkersJson;
  final Value<int> rowid;
  const WorkOccurrenceCoworkerRowsCompanion({
    this.shiftItemId = const Value.absent(),
    this.occurrenceDate = const Value.absent(),
    this.rosterCode = const Value.absent(),
    this.employerName = const Value.absent(),
    this.coworkersJson = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WorkOccurrenceCoworkerRowsCompanion.insert({
    required String shiftItemId,
    required String occurrenceDate,
    required String rosterCode,
    this.employerName = const Value.absent(),
    required String coworkersJson,
    this.rowid = const Value.absent(),
  }) : shiftItemId = Value(shiftItemId),
       occurrenceDate = Value(occurrenceDate),
       rosterCode = Value(rosterCode),
       coworkersJson = Value(coworkersJson);
  static Insertable<WorkOccurrenceCoworkerRow> custom({
    Expression<String>? shiftItemId,
    Expression<String>? occurrenceDate,
    Expression<String>? rosterCode,
    Expression<String>? employerName,
    Expression<String>? coworkersJson,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (shiftItemId != null) 'shift_item_id': shiftItemId,
      if (occurrenceDate != null) 'occurrence_date': occurrenceDate,
      if (rosterCode != null) 'roster_code': rosterCode,
      if (employerName != null) 'employer_name': employerName,
      if (coworkersJson != null) 'coworkers_json': coworkersJson,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WorkOccurrenceCoworkerRowsCompanion copyWith({
    Value<String>? shiftItemId,
    Value<String>? occurrenceDate,
    Value<String>? rosterCode,
    Value<String?>? employerName,
    Value<String>? coworkersJson,
    Value<int>? rowid,
  }) {
    return WorkOccurrenceCoworkerRowsCompanion(
      shiftItemId: shiftItemId ?? this.shiftItemId,
      occurrenceDate: occurrenceDate ?? this.occurrenceDate,
      rosterCode: rosterCode ?? this.rosterCode,
      employerName: employerName ?? this.employerName,
      coworkersJson: coworkersJson ?? this.coworkersJson,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (shiftItemId.present) {
      map['shift_item_id'] = Variable<String>(shiftItemId.value);
    }
    if (occurrenceDate.present) {
      map['occurrence_date'] = Variable<String>(occurrenceDate.value);
    }
    if (rosterCode.present) {
      map['roster_code'] = Variable<String>(rosterCode.value);
    }
    if (employerName.present) {
      map['employer_name'] = Variable<String>(employerName.value);
    }
    if (coworkersJson.present) {
      map['coworkers_json'] = Variable<String>(coworkersJson.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WorkOccurrenceCoworkerRowsCompanion(')
          ..write('shiftItemId: $shiftItemId, ')
          ..write('occurrenceDate: $occurrenceDate, ')
          ..write('rosterCode: $rosterCode, ')
          ..write('employerName: $employerName, ')
          ..write('coworkersJson: $coworkersJson, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WorkSessionRowsTable extends WorkSessionRows
    with TableInfo<$WorkSessionRowsTable, WorkSessionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WorkSessionRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _scheduleItemIdMeta = const VerificationMeta(
    'scheduleItemId',
  );
  @override
  late final GeneratedColumn<String> scheduleItemId = GeneratedColumn<String>(
    'schedule_item_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES schedule_rows (id) ON DELETE SET NULL',
    ),
  );
  static const VerificationMeta _occurrenceDateMeta = const VerificationMeta(
    'occurrenceDate',
  );
  @override
  late final GeneratedColumn<String> occurrenceDate = GeneratedColumn<String>(
    'occurrence_date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _categoryMeta = const VerificationMeta(
    'category',
  );
  @override
  late final GeneratedColumn<int> category = GeneratedColumn<int>(
    'category',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _employerNameMeta = const VerificationMeta(
    'employerName',
  );
  @override
  late final GeneratedColumn<String> employerName = GeneratedColumn<String>(
    'employer_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _codeMeta = const VerificationMeta('code');
  @override
  late final GeneratedColumn<String> code = GeneratedColumn<String>(
    'code',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _timeZoneIdMeta = const VerificationMeta(
    'timeZoneId',
  );
  @override
  late final GeneratedColumn<String> timeZoneId = GeneratedColumn<String>(
    'time_zone_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _supervisorNameMeta = const VerificationMeta(
    'supervisorName',
  );
  @override
  late final GeneratedColumn<String> supervisorName = GeneratedColumn<String>(
    'supervisor_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _coworkersJsonMeta = const VerificationMeta(
    'coworkersJson',
  );
  @override
  late final GeneratedColumn<String> coworkersJson = GeneratedColumn<String>(
    'coworkers_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _intervalsJsonMeta = const VerificationMeta(
    'intervalsJson',
  );
  @override
  late final GeneratedColumn<String> intervalsJson = GeneratedColumn<String>(
    'intervals_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _completedAtMeta = const VerificationMeta(
    'completedAt',
  );
  @override
  late final GeneratedColumn<String> completedAt = GeneratedColumn<String>(
    'completed_at',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    scheduleItemId,
    occurrenceDate,
    title,
    category,
    employerName,
    code,
    timeZoneId,
    supervisorName,
    coworkersJson,
    intervalsJson,
    completedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'work_session_rows';
  @override
  VerificationContext validateIntegrity(
    Insertable<WorkSessionRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('schedule_item_id')) {
      context.handle(
        _scheduleItemIdMeta,
        scheduleItemId.isAcceptableOrUnknown(
          data['schedule_item_id']!,
          _scheduleItemIdMeta,
        ),
      );
    }
    if (data.containsKey('occurrence_date')) {
      context.handle(
        _occurrenceDateMeta,
        occurrenceDate.isAcceptableOrUnknown(
          data['occurrence_date']!,
          _occurrenceDateMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_occurrenceDateMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('category')) {
      context.handle(
        _categoryMeta,
        category.isAcceptableOrUnknown(data['category']!, _categoryMeta),
      );
    } else if (isInserting) {
      context.missing(_categoryMeta);
    }
    if (data.containsKey('employer_name')) {
      context.handle(
        _employerNameMeta,
        employerName.isAcceptableOrUnknown(
          data['employer_name']!,
          _employerNameMeta,
        ),
      );
    }
    if (data.containsKey('code')) {
      context.handle(
        _codeMeta,
        code.isAcceptableOrUnknown(data['code']!, _codeMeta),
      );
    }
    if (data.containsKey('time_zone_id')) {
      context.handle(
        _timeZoneIdMeta,
        timeZoneId.isAcceptableOrUnknown(
          data['time_zone_id']!,
          _timeZoneIdMeta,
        ),
      );
    }
    if (data.containsKey('supervisor_name')) {
      context.handle(
        _supervisorNameMeta,
        supervisorName.isAcceptableOrUnknown(
          data['supervisor_name']!,
          _supervisorNameMeta,
        ),
      );
    }
    if (data.containsKey('coworkers_json')) {
      context.handle(
        _coworkersJsonMeta,
        coworkersJson.isAcceptableOrUnknown(
          data['coworkers_json']!,
          _coworkersJsonMeta,
        ),
      );
    }
    if (data.containsKey('intervals_json')) {
      context.handle(
        _intervalsJsonMeta,
        intervalsJson.isAcceptableOrUnknown(
          data['intervals_json']!,
          _intervalsJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_intervalsJsonMeta);
    }
    if (data.containsKey('completed_at')) {
      context.handle(
        _completedAtMeta,
        completedAt.isAcceptableOrUnknown(
          data['completed_at']!,
          _completedAtMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  WorkSessionRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WorkSessionRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      scheduleItemId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}schedule_item_id'],
      ),
      occurrenceDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}occurrence_date'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      category: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}category'],
      )!,
      employerName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}employer_name'],
      ),
      code: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}code'],
      ),
      timeZoneId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}time_zone_id'],
      ),
      supervisorName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}supervisor_name'],
      ),
      coworkersJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}coworkers_json'],
      )!,
      intervalsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}intervals_json'],
      )!,
      completedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}completed_at'],
      ),
    );
  }

  @override
  $WorkSessionRowsTable createAlias(String alias) {
    return $WorkSessionRowsTable(attachedDatabase, alias);
  }
}

class WorkSessionRow extends DataClass implements Insertable<WorkSessionRow> {
  final String id;
  final String? scheduleItemId;
  final String occurrenceDate;
  final String title;
  final int category;
  final String? employerName;
  final String? code;
  final String? timeZoneId;
  final String? supervisorName;
  final String coworkersJson;
  final String intervalsJson;
  final String? completedAt;
  const WorkSessionRow({
    required this.id,
    this.scheduleItemId,
    required this.occurrenceDate,
    required this.title,
    required this.category,
    this.employerName,
    this.code,
    this.timeZoneId,
    this.supervisorName,
    required this.coworkersJson,
    required this.intervalsJson,
    this.completedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    if (!nullToAbsent || scheduleItemId != null) {
      map['schedule_item_id'] = Variable<String>(scheduleItemId);
    }
    map['occurrence_date'] = Variable<String>(occurrenceDate);
    map['title'] = Variable<String>(title);
    map['category'] = Variable<int>(category);
    if (!nullToAbsent || employerName != null) {
      map['employer_name'] = Variable<String>(employerName);
    }
    if (!nullToAbsent || code != null) {
      map['code'] = Variable<String>(code);
    }
    if (!nullToAbsent || timeZoneId != null) {
      map['time_zone_id'] = Variable<String>(timeZoneId);
    }
    if (!nullToAbsent || supervisorName != null) {
      map['supervisor_name'] = Variable<String>(supervisorName);
    }
    map['coworkers_json'] = Variable<String>(coworkersJson);
    map['intervals_json'] = Variable<String>(intervalsJson);
    if (!nullToAbsent || completedAt != null) {
      map['completed_at'] = Variable<String>(completedAt);
    }
    return map;
  }

  WorkSessionRowsCompanion toCompanion(bool nullToAbsent) {
    return WorkSessionRowsCompanion(
      id: Value(id),
      scheduleItemId: scheduleItemId == null && nullToAbsent
          ? const Value.absent()
          : Value(scheduleItemId),
      occurrenceDate: Value(occurrenceDate),
      title: Value(title),
      category: Value(category),
      employerName: employerName == null && nullToAbsent
          ? const Value.absent()
          : Value(employerName),
      code: code == null && nullToAbsent ? const Value.absent() : Value(code),
      timeZoneId: timeZoneId == null && nullToAbsent
          ? const Value.absent()
          : Value(timeZoneId),
      supervisorName: supervisorName == null && nullToAbsent
          ? const Value.absent()
          : Value(supervisorName),
      coworkersJson: Value(coworkersJson),
      intervalsJson: Value(intervalsJson),
      completedAt: completedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(completedAt),
    );
  }

  factory WorkSessionRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WorkSessionRow(
      id: serializer.fromJson<String>(json['id']),
      scheduleItemId: serializer.fromJson<String?>(json['scheduleItemId']),
      occurrenceDate: serializer.fromJson<String>(json['occurrenceDate']),
      title: serializer.fromJson<String>(json['title']),
      category: serializer.fromJson<int>(json['category']),
      employerName: serializer.fromJson<String?>(json['employerName']),
      code: serializer.fromJson<String?>(json['code']),
      timeZoneId: serializer.fromJson<String?>(json['timeZoneId']),
      supervisorName: serializer.fromJson<String?>(json['supervisorName']),
      coworkersJson: serializer.fromJson<String>(json['coworkersJson']),
      intervalsJson: serializer.fromJson<String>(json['intervalsJson']),
      completedAt: serializer.fromJson<String?>(json['completedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'scheduleItemId': serializer.toJson<String?>(scheduleItemId),
      'occurrenceDate': serializer.toJson<String>(occurrenceDate),
      'title': serializer.toJson<String>(title),
      'category': serializer.toJson<int>(category),
      'employerName': serializer.toJson<String?>(employerName),
      'code': serializer.toJson<String?>(code),
      'timeZoneId': serializer.toJson<String?>(timeZoneId),
      'supervisorName': serializer.toJson<String?>(supervisorName),
      'coworkersJson': serializer.toJson<String>(coworkersJson),
      'intervalsJson': serializer.toJson<String>(intervalsJson),
      'completedAt': serializer.toJson<String?>(completedAt),
    };
  }

  WorkSessionRow copyWith({
    String? id,
    Value<String?> scheduleItemId = const Value.absent(),
    String? occurrenceDate,
    String? title,
    int? category,
    Value<String?> employerName = const Value.absent(),
    Value<String?> code = const Value.absent(),
    Value<String?> timeZoneId = const Value.absent(),
    Value<String?> supervisorName = const Value.absent(),
    String? coworkersJson,
    String? intervalsJson,
    Value<String?> completedAt = const Value.absent(),
  }) => WorkSessionRow(
    id: id ?? this.id,
    scheduleItemId: scheduleItemId.present
        ? scheduleItemId.value
        : this.scheduleItemId,
    occurrenceDate: occurrenceDate ?? this.occurrenceDate,
    title: title ?? this.title,
    category: category ?? this.category,
    employerName: employerName.present ? employerName.value : this.employerName,
    code: code.present ? code.value : this.code,
    timeZoneId: timeZoneId.present ? timeZoneId.value : this.timeZoneId,
    supervisorName: supervisorName.present
        ? supervisorName.value
        : this.supervisorName,
    coworkersJson: coworkersJson ?? this.coworkersJson,
    intervalsJson: intervalsJson ?? this.intervalsJson,
    completedAt: completedAt.present ? completedAt.value : this.completedAt,
  );
  WorkSessionRow copyWithCompanion(WorkSessionRowsCompanion data) {
    return WorkSessionRow(
      id: data.id.present ? data.id.value : this.id,
      scheduleItemId: data.scheduleItemId.present
          ? data.scheduleItemId.value
          : this.scheduleItemId,
      occurrenceDate: data.occurrenceDate.present
          ? data.occurrenceDate.value
          : this.occurrenceDate,
      title: data.title.present ? data.title.value : this.title,
      category: data.category.present ? data.category.value : this.category,
      employerName: data.employerName.present
          ? data.employerName.value
          : this.employerName,
      code: data.code.present ? data.code.value : this.code,
      timeZoneId: data.timeZoneId.present
          ? data.timeZoneId.value
          : this.timeZoneId,
      supervisorName: data.supervisorName.present
          ? data.supervisorName.value
          : this.supervisorName,
      coworkersJson: data.coworkersJson.present
          ? data.coworkersJson.value
          : this.coworkersJson,
      intervalsJson: data.intervalsJson.present
          ? data.intervalsJson.value
          : this.intervalsJson,
      completedAt: data.completedAt.present
          ? data.completedAt.value
          : this.completedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WorkSessionRow(')
          ..write('id: $id, ')
          ..write('scheduleItemId: $scheduleItemId, ')
          ..write('occurrenceDate: $occurrenceDate, ')
          ..write('title: $title, ')
          ..write('category: $category, ')
          ..write('employerName: $employerName, ')
          ..write('code: $code, ')
          ..write('timeZoneId: $timeZoneId, ')
          ..write('supervisorName: $supervisorName, ')
          ..write('coworkersJson: $coworkersJson, ')
          ..write('intervalsJson: $intervalsJson, ')
          ..write('completedAt: $completedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    scheduleItemId,
    occurrenceDate,
    title,
    category,
    employerName,
    code,
    timeZoneId,
    supervisorName,
    coworkersJson,
    intervalsJson,
    completedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WorkSessionRow &&
          other.id == this.id &&
          other.scheduleItemId == this.scheduleItemId &&
          other.occurrenceDate == this.occurrenceDate &&
          other.title == this.title &&
          other.category == this.category &&
          other.employerName == this.employerName &&
          other.code == this.code &&
          other.timeZoneId == this.timeZoneId &&
          other.supervisorName == this.supervisorName &&
          other.coworkersJson == this.coworkersJson &&
          other.intervalsJson == this.intervalsJson &&
          other.completedAt == this.completedAt);
}

class WorkSessionRowsCompanion extends UpdateCompanion<WorkSessionRow> {
  final Value<String> id;
  final Value<String?> scheduleItemId;
  final Value<String> occurrenceDate;
  final Value<String> title;
  final Value<int> category;
  final Value<String?> employerName;
  final Value<String?> code;
  final Value<String?> timeZoneId;
  final Value<String?> supervisorName;
  final Value<String> coworkersJson;
  final Value<String> intervalsJson;
  final Value<String?> completedAt;
  final Value<int> rowid;
  const WorkSessionRowsCompanion({
    this.id = const Value.absent(),
    this.scheduleItemId = const Value.absent(),
    this.occurrenceDate = const Value.absent(),
    this.title = const Value.absent(),
    this.category = const Value.absent(),
    this.employerName = const Value.absent(),
    this.code = const Value.absent(),
    this.timeZoneId = const Value.absent(),
    this.supervisorName = const Value.absent(),
    this.coworkersJson = const Value.absent(),
    this.intervalsJson = const Value.absent(),
    this.completedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WorkSessionRowsCompanion.insert({
    required String id,
    this.scheduleItemId = const Value.absent(),
    required String occurrenceDate,
    required String title,
    required int category,
    this.employerName = const Value.absent(),
    this.code = const Value.absent(),
    this.timeZoneId = const Value.absent(),
    this.supervisorName = const Value.absent(),
    this.coworkersJson = const Value.absent(),
    required String intervalsJson,
    this.completedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       occurrenceDate = Value(occurrenceDate),
       title = Value(title),
       category = Value(category),
       intervalsJson = Value(intervalsJson);
  static Insertable<WorkSessionRow> custom({
    Expression<String>? id,
    Expression<String>? scheduleItemId,
    Expression<String>? occurrenceDate,
    Expression<String>? title,
    Expression<int>? category,
    Expression<String>? employerName,
    Expression<String>? code,
    Expression<String>? timeZoneId,
    Expression<String>? supervisorName,
    Expression<String>? coworkersJson,
    Expression<String>? intervalsJson,
    Expression<String>? completedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (scheduleItemId != null) 'schedule_item_id': scheduleItemId,
      if (occurrenceDate != null) 'occurrence_date': occurrenceDate,
      if (title != null) 'title': title,
      if (category != null) 'category': category,
      if (employerName != null) 'employer_name': employerName,
      if (code != null) 'code': code,
      if (timeZoneId != null) 'time_zone_id': timeZoneId,
      if (supervisorName != null) 'supervisor_name': supervisorName,
      if (coworkersJson != null) 'coworkers_json': coworkersJson,
      if (intervalsJson != null) 'intervals_json': intervalsJson,
      if (completedAt != null) 'completed_at': completedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WorkSessionRowsCompanion copyWith({
    Value<String>? id,
    Value<String?>? scheduleItemId,
    Value<String>? occurrenceDate,
    Value<String>? title,
    Value<int>? category,
    Value<String?>? employerName,
    Value<String?>? code,
    Value<String?>? timeZoneId,
    Value<String?>? supervisorName,
    Value<String>? coworkersJson,
    Value<String>? intervalsJson,
    Value<String?>? completedAt,
    Value<int>? rowid,
  }) {
    return WorkSessionRowsCompanion(
      id: id ?? this.id,
      scheduleItemId: scheduleItemId ?? this.scheduleItemId,
      occurrenceDate: occurrenceDate ?? this.occurrenceDate,
      title: title ?? this.title,
      category: category ?? this.category,
      employerName: employerName ?? this.employerName,
      code: code ?? this.code,
      timeZoneId: timeZoneId ?? this.timeZoneId,
      supervisorName: supervisorName ?? this.supervisorName,
      coworkersJson: coworkersJson ?? this.coworkersJson,
      intervalsJson: intervalsJson ?? this.intervalsJson,
      completedAt: completedAt ?? this.completedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (scheduleItemId.present) {
      map['schedule_item_id'] = Variable<String>(scheduleItemId.value);
    }
    if (occurrenceDate.present) {
      map['occurrence_date'] = Variable<String>(occurrenceDate.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (category.present) {
      map['category'] = Variable<int>(category.value);
    }
    if (employerName.present) {
      map['employer_name'] = Variable<String>(employerName.value);
    }
    if (code.present) {
      map['code'] = Variable<String>(code.value);
    }
    if (timeZoneId.present) {
      map['time_zone_id'] = Variable<String>(timeZoneId.value);
    }
    if (supervisorName.present) {
      map['supervisor_name'] = Variable<String>(supervisorName.value);
    }
    if (coworkersJson.present) {
      map['coworkers_json'] = Variable<String>(coworkersJson.value);
    }
    if (intervalsJson.present) {
      map['intervals_json'] = Variable<String>(intervalsJson.value);
    }
    if (completedAt.present) {
      map['completed_at'] = Variable<String>(completedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WorkSessionRowsCompanion(')
          ..write('id: $id, ')
          ..write('scheduleItemId: $scheduleItemId, ')
          ..write('occurrenceDate: $occurrenceDate, ')
          ..write('title: $title, ')
          ..write('category: $category, ')
          ..write('employerName: $employerName, ')
          ..write('code: $code, ')
          ..write('timeZoneId: $timeZoneId, ')
          ..write('supervisorName: $supervisorName, ')
          ..write('coworkersJson: $coworkersJson, ')
          ..write('intervalsJson: $intervalsJson, ')
          ..write('completedAt: $completedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$ScheduleDatabase extends GeneratedDatabase {
  _$ScheduleDatabase(QueryExecutor e) : super(e);
  $ScheduleDatabaseManager get managers => $ScheduleDatabaseManager(this);
  late final $AcademicTermRowsTable academicTermRows = $AcademicTermRowsTable(
    this,
  );
  late final $ScheduleRowsTable scheduleRows = $ScheduleRowsTable(this);
  late final $IntervalRowsTable intervalRows = $IntervalRowsTable(this);
  late final $PreferenceRowsTable preferenceRows = $PreferenceRowsTable(this);
  late final $WorkCodeLegendRowsTable workCodeLegendRows =
      $WorkCodeLegendRowsTable(this);
  late final $ScheduleImportHistoryRowsTable scheduleImportHistoryRows =
      $ScheduleImportHistoryRowsTable(this);
  late final $SupervisorProfileRowsTable supervisorProfileRows =
      $SupervisorProfileRowsTable(this);
  late final $WorkOvertimeRowsTable workOvertimeRows = $WorkOvertimeRowsTable(
    this,
  );
  late final $WorkFinishTimeCorrectionRowsTable workFinishTimeCorrectionRows =
      $WorkFinishTimeCorrectionRowsTable(this);
  late final $WorkOccurrenceCoworkerRowsTable workOccurrenceCoworkerRows =
      $WorkOccurrenceCoworkerRowsTable(this);
  late final $WorkSessionRowsTable workSessionRows = $WorkSessionRowsTable(
    this,
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    academicTermRows,
    scheduleRows,
    intervalRows,
    preferenceRows,
    workCodeLegendRows,
    scheduleImportHistoryRows,
    supervisorProfileRows,
    workOvertimeRows,
    workFinishTimeCorrectionRows,
    workOccurrenceCoworkerRows,
    workSessionRows,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'academic_term_rows',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('schedule_rows', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'schedule_rows',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('interval_rows', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'schedule_rows',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('work_overtime_rows', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'schedule_rows',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [
        TableUpdate(
          'work_finish_time_correction_rows',
          kind: UpdateKind.delete,
        ),
      ],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'schedule_rows',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [
        TableUpdate('work_occurrence_coworker_rows', kind: UpdateKind.delete),
      ],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'schedule_rows',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('work_session_rows', kind: UpdateKind.update)],
    ),
  ]);
}

typedef $$AcademicTermRowsTableCreateCompanionBuilder =
    AcademicTermRowsCompanion Function({
      required String id,
      required String institution,
      required String name,
      required String startDate,
      required String endDate,
      Value<int> rowid,
    });
typedef $$AcademicTermRowsTableUpdateCompanionBuilder =
    AcademicTermRowsCompanion Function({
      Value<String> id,
      Value<String> institution,
      Value<String> name,
      Value<String> startDate,
      Value<String> endDate,
      Value<int> rowid,
    });

final class $$AcademicTermRowsTableReferences
    extends
        BaseReferences<
          _$ScheduleDatabase,
          $AcademicTermRowsTable,
          AcademicTermRow
        > {
  $$AcademicTermRowsTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static MultiTypedResultKey<$ScheduleRowsTable, List<ScheduleRow>>
  _scheduleRowsRefsTable(_$ScheduleDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.scheduleRows,
        aliasName: 'academic_term_rows__id__schedule_rows__academic_term_id',
      );

  $$ScheduleRowsTableProcessedTableManager get scheduleRowsRefs {
    final manager = $$ScheduleRowsTableTableManager(
      $_db,
      $_db.scheduleRows,
    ).filter((f) => f.academicTermId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_scheduleRowsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$AcademicTermRowsTableFilterComposer
    extends Composer<_$ScheduleDatabase, $AcademicTermRowsTable> {
  $$AcademicTermRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get institution => $composableBuilder(
    column: $table.institution,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get startDate => $composableBuilder(
    column: $table.startDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get endDate => $composableBuilder(
    column: $table.endDate,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> scheduleRowsRefs(
    Expression<bool> Function($$ScheduleRowsTableFilterComposer f) f,
  ) {
    final $$ScheduleRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.academicTermId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableFilterComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$AcademicTermRowsTableOrderingComposer
    extends Composer<_$ScheduleDatabase, $AcademicTermRowsTable> {
  $$AcademicTermRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get institution => $composableBuilder(
    column: $table.institution,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get startDate => $composableBuilder(
    column: $table.startDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get endDate => $composableBuilder(
    column: $table.endDate,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AcademicTermRowsTableAnnotationComposer
    extends Composer<_$ScheduleDatabase, $AcademicTermRowsTable> {
  $$AcademicTermRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get institution => $composableBuilder(
    column: $table.institution,
    builder: (column) => column,
  );

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get startDate =>
      $composableBuilder(column: $table.startDate, builder: (column) => column);

  GeneratedColumn<String> get endDate =>
      $composableBuilder(column: $table.endDate, builder: (column) => column);

  Expression<T> scheduleRowsRefs<T extends Object>(
    Expression<T> Function($$ScheduleRowsTableAnnotationComposer a) f,
  ) {
    final $$ScheduleRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.academicTermId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$AcademicTermRowsTableTableManager
    extends
        RootTableManager<
          _$ScheduleDatabase,
          $AcademicTermRowsTable,
          AcademicTermRow,
          $$AcademicTermRowsTableFilterComposer,
          $$AcademicTermRowsTableOrderingComposer,
          $$AcademicTermRowsTableAnnotationComposer,
          $$AcademicTermRowsTableCreateCompanionBuilder,
          $$AcademicTermRowsTableUpdateCompanionBuilder,
          (AcademicTermRow, $$AcademicTermRowsTableReferences),
          AcademicTermRow,
          PrefetchHooks Function({bool scheduleRowsRefs})
        > {
  $$AcademicTermRowsTableTableManager(
    _$ScheduleDatabase db,
    $AcademicTermRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AcademicTermRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AcademicTermRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AcademicTermRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> institution = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> startDate = const Value.absent(),
                Value<String> endDate = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AcademicTermRowsCompanion(
                id: id,
                institution: institution,
                name: name,
                startDate: startDate,
                endDate: endDate,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String institution,
                required String name,
                required String startDate,
                required String endDate,
                Value<int> rowid = const Value.absent(),
              }) => AcademicTermRowsCompanion.insert(
                id: id,
                institution: institution,
                name: name,
                startDate: startDate,
                endDate: endDate,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$AcademicTermRowsTable, AcademicTermRow>(table),
                  $$AcademicTermRowsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({scheduleRowsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (scheduleRowsRefs) db.scheduleRows],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (scheduleRowsRefs)
                    await $_getPrefetchedDataByColumns<
                      AcademicTermRow,
                      $AcademicTermRowsTable,
                      ScheduleRow,
                      $ScheduleRowsTable
                    >(
                      currentTable: table,
                      referencedTable: $$AcademicTermRowsTableReferences
                          ._scheduleRowsRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$AcademicTermRowsTableReferences(
                            db,
                            table,
                            p0,
                          ).scheduleRowsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'academic_term_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$AcademicTermRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$ScheduleDatabase,
      $AcademicTermRowsTable,
      AcademicTermRow,
      $$AcademicTermRowsTableFilterComposer,
      $$AcademicTermRowsTableOrderingComposer,
      $$AcademicTermRowsTableAnnotationComposer,
      $$AcademicTermRowsTableCreateCompanionBuilder,
      $$AcademicTermRowsTableUpdateCompanionBuilder,
      (AcademicTermRow, $$AcademicTermRowsTableReferences),
      AcademicTermRow,
      PrefetchHooks Function({bool scheduleRowsRefs})
    >;
typedef $$ScheduleRowsTableCreateCompanionBuilder =
    ScheduleRowsCompanion Function({
      required String id,
      required int kind,
      required String title,
      required String startDate,
      Value<String?> timeZoneId,
      Value<String?> code,
      Value<String?> codeMeaning,
      Value<String?> employerName,
      Value<String?> departmentName,
      Value<String?> jobRole,
      Value<String?> location,
      Value<String?> notes,
      Value<String?> reportingInstruction,
      Value<String?> supervisorName,
      Value<String?> supervisorPhone,
      Value<String?> contactName,
      Value<String?> contactPhone,
      Value<String> coworkersJson,
      Value<String?> academicTermId,
      Value<String?> weekdays,
      Value<String?> untilDate,
      Value<String?> exceptionDates,
      Value<bool> isDayOff,
      Value<int?> workCategory,
      Value<int?> deadlineType,
      Value<bool> allDay,
      Value<String?> importFormat,
      Value<String?> importUid,
      Value<String?> importSourceName,
      Value<String?> importSourceText,
      Value<String?> importedAt,
      Value<int?> reminderMinutesBefore,
      Value<bool> isCompleted,
      Value<String?> actualIntervalsJson,
      Value<int> rowid,
    });
typedef $$ScheduleRowsTableUpdateCompanionBuilder =
    ScheduleRowsCompanion Function({
      Value<String> id,
      Value<int> kind,
      Value<String> title,
      Value<String> startDate,
      Value<String?> timeZoneId,
      Value<String?> code,
      Value<String?> codeMeaning,
      Value<String?> employerName,
      Value<String?> departmentName,
      Value<String?> jobRole,
      Value<String?> location,
      Value<String?> notes,
      Value<String?> reportingInstruction,
      Value<String?> supervisorName,
      Value<String?> supervisorPhone,
      Value<String?> contactName,
      Value<String?> contactPhone,
      Value<String> coworkersJson,
      Value<String?> academicTermId,
      Value<String?> weekdays,
      Value<String?> untilDate,
      Value<String?> exceptionDates,
      Value<bool> isDayOff,
      Value<int?> workCategory,
      Value<int?> deadlineType,
      Value<bool> allDay,
      Value<String?> importFormat,
      Value<String?> importUid,
      Value<String?> importSourceName,
      Value<String?> importSourceText,
      Value<String?> importedAt,
      Value<int?> reminderMinutesBefore,
      Value<bool> isCompleted,
      Value<String?> actualIntervalsJson,
      Value<int> rowid,
    });

final class $$ScheduleRowsTableReferences
    extends
        BaseReferences<_$ScheduleDatabase, $ScheduleRowsTable, ScheduleRow> {
  $$ScheduleRowsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $AcademicTermRowsTable _academicTermIdTable(_$ScheduleDatabase db) =>
      db.academicTermRows.createAlias(
        'schedule_rows__academic_term_id__academic_term_rows__id',
      );

  $$AcademicTermRowsTableProcessedTableManager? get academicTermId {
    final $_column = $_itemColumn<String>('academic_term_id');
    if ($_column == null) return null;
    final manager = $$AcademicTermRowsTableTableManager(
      $_db,
      $_db.academicTermRows,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_academicTermIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static MultiTypedResultKey<$IntervalRowsTable, List<IntervalRow>>
  _intervalRowsRefsTable(_$ScheduleDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.intervalRows,
        aliasName: 'schedule_rows__id__interval_rows__item_id',
      );

  $$IntervalRowsTableProcessedTableManager get intervalRowsRefs {
    final manager = $$IntervalRowsTableTableManager(
      $_db,
      $_db.intervalRows,
    ).filter((f) => f.itemId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_intervalRowsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$WorkOvertimeRowsTable, List<WorkOvertimeRow>>
  _workOvertimeRowsRefsTable(_$ScheduleDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.workOvertimeRows,
        aliasName: 'schedule_rows__id__work_overtime_rows__shift_item_id',
      );

  $$WorkOvertimeRowsTableProcessedTableManager get workOvertimeRowsRefs {
    final manager = $$WorkOvertimeRowsTableTableManager(
      $_db,
      $_db.workOvertimeRows,
    ).filter((f) => f.shiftItemId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _workOvertimeRowsRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<
    $WorkFinishTimeCorrectionRowsTable,
    List<WorkFinishTimeCorrectionRow>
  >
  _workFinishTimeCorrectionRowsRefsTable(
    _$ScheduleDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.workFinishTimeCorrectionRows,
    aliasName:
        'schedule_rows__id__work_finish_time_correction_rows__shift_item_id',
  );

  $$WorkFinishTimeCorrectionRowsTableProcessedTableManager
  get workFinishTimeCorrectionRowsRefs {
    final manager = $$WorkFinishTimeCorrectionRowsTableTableManager(
      $_db,
      $_db.workFinishTimeCorrectionRows,
    ).filter((f) => f.shiftItemId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _workFinishTimeCorrectionRowsRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<
    $WorkOccurrenceCoworkerRowsTable,
    List<WorkOccurrenceCoworkerRow>
  >
  _workOccurrenceCoworkerRowsRefsTable(_$ScheduleDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.workOccurrenceCoworkerRows,
        aliasName:
            'schedule_rows__id__work_occurrence_coworker_rows__shift_item_id',
      );

  $$WorkOccurrenceCoworkerRowsTableProcessedTableManager
  get workOccurrenceCoworkerRowsRefs {
    final manager = $$WorkOccurrenceCoworkerRowsTableTableManager(
      $_db,
      $_db.workOccurrenceCoworkerRows,
    ).filter((f) => f.shiftItemId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _workOccurrenceCoworkerRowsRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$WorkSessionRowsTable, List<WorkSessionRow>>
  _workSessionRowsRefsTable(_$ScheduleDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.workSessionRows,
        aliasName: 'schedule_rows__id__work_session_rows__schedule_item_id',
      );

  $$WorkSessionRowsTableProcessedTableManager get workSessionRowsRefs {
    final manager = $$WorkSessionRowsTableTableManager(
      $_db,
      $_db.workSessionRows,
    ).filter((f) => f.scheduleItemId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _workSessionRowsRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$ScheduleRowsTableFilterComposer
    extends Composer<_$ScheduleDatabase, $ScheduleRowsTable> {
  $$ScheduleRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get startDate => $composableBuilder(
    column: $table.startDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get timeZoneId => $composableBuilder(
    column: $table.timeZoneId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get code => $composableBuilder(
    column: $table.code,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get codeMeaning => $composableBuilder(
    column: $table.codeMeaning,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get employerName => $composableBuilder(
    column: $table.employerName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get departmentName => $composableBuilder(
    column: $table.departmentName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get jobRole => $composableBuilder(
    column: $table.jobRole,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get location => $composableBuilder(
    column: $table.location,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get reportingInstruction => $composableBuilder(
    column: $table.reportingInstruction,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get supervisorName => $composableBuilder(
    column: $table.supervisorName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get supervisorPhone => $composableBuilder(
    column: $table.supervisorPhone,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get contactName => $composableBuilder(
    column: $table.contactName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get contactPhone => $composableBuilder(
    column: $table.contactPhone,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get coworkersJson => $composableBuilder(
    column: $table.coworkersJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get weekdays => $composableBuilder(
    column: $table.weekdays,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get untilDate => $composableBuilder(
    column: $table.untilDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get exceptionDates => $composableBuilder(
    column: $table.exceptionDates,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isDayOff => $composableBuilder(
    column: $table.isDayOff,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get workCategory => $composableBuilder(
    column: $table.workCategory,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get deadlineType => $composableBuilder(
    column: $table.deadlineType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get allDay => $composableBuilder(
    column: $table.allDay,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get importFormat => $composableBuilder(
    column: $table.importFormat,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get importUid => $composableBuilder(
    column: $table.importUid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get importSourceName => $composableBuilder(
    column: $table.importSourceName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get importSourceText => $composableBuilder(
    column: $table.importSourceText,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get importedAt => $composableBuilder(
    column: $table.importedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get reminderMinutesBefore => $composableBuilder(
    column: $table.reminderMinutesBefore,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isCompleted => $composableBuilder(
    column: $table.isCompleted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get actualIntervalsJson => $composableBuilder(
    column: $table.actualIntervalsJson,
    builder: (column) => ColumnFilters(column),
  );

  $$AcademicTermRowsTableFilterComposer get academicTermId {
    final $$AcademicTermRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.academicTermId,
      referencedTable: $db.academicTermRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AcademicTermRowsTableFilterComposer(
            $db: $db,
            $table: $db.academicTermRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> intervalRowsRefs(
    Expression<bool> Function($$IntervalRowsTableFilterComposer f) f,
  ) {
    final $$IntervalRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.intervalRows,
      getReferencedColumn: (t) => t.itemId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$IntervalRowsTableFilterComposer(
            $db: $db,
            $table: $db.intervalRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> workOvertimeRowsRefs(
    Expression<bool> Function($$WorkOvertimeRowsTableFilterComposer f) f,
  ) {
    final $$WorkOvertimeRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.workOvertimeRows,
      getReferencedColumn: (t) => t.shiftItemId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WorkOvertimeRowsTableFilterComposer(
            $db: $db,
            $table: $db.workOvertimeRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> workFinishTimeCorrectionRowsRefs(
    Expression<bool> Function(
      $$WorkFinishTimeCorrectionRowsTableFilterComposer f,
    )
    f,
  ) {
    final $$WorkFinishTimeCorrectionRowsTableFilterComposer composer =
        $composerBuilder(
          composer: this,
          getCurrentColumn: (t) => t.id,
          referencedTable: $db.workFinishTimeCorrectionRows,
          getReferencedColumn: (t) => t.shiftItemId,
          builder:
              (
                joinBuilder, {
                $addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer,
              }) => $$WorkFinishTimeCorrectionRowsTableFilterComposer(
                $db: $db,
                $table: $db.workFinishTimeCorrectionRows,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer:
                    $removeJoinBuilderFromRootComposer,
              ),
        );
    return f(composer);
  }

  Expression<bool> workOccurrenceCoworkerRowsRefs(
    Expression<bool> Function($$WorkOccurrenceCoworkerRowsTableFilterComposer f)
    f,
  ) {
    final $$WorkOccurrenceCoworkerRowsTableFilterComposer composer =
        $composerBuilder(
          composer: this,
          getCurrentColumn: (t) => t.id,
          referencedTable: $db.workOccurrenceCoworkerRows,
          getReferencedColumn: (t) => t.shiftItemId,
          builder:
              (
                joinBuilder, {
                $addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer,
              }) => $$WorkOccurrenceCoworkerRowsTableFilterComposer(
                $db: $db,
                $table: $db.workOccurrenceCoworkerRows,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer:
                    $removeJoinBuilderFromRootComposer,
              ),
        );
    return f(composer);
  }

  Expression<bool> workSessionRowsRefs(
    Expression<bool> Function($$WorkSessionRowsTableFilterComposer f) f,
  ) {
    final $$WorkSessionRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.workSessionRows,
      getReferencedColumn: (t) => t.scheduleItemId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WorkSessionRowsTableFilterComposer(
            $db: $db,
            $table: $db.workSessionRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ScheduleRowsTableOrderingComposer
    extends Composer<_$ScheduleDatabase, $ScheduleRowsTable> {
  $$ScheduleRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get startDate => $composableBuilder(
    column: $table.startDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get timeZoneId => $composableBuilder(
    column: $table.timeZoneId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get code => $composableBuilder(
    column: $table.code,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get codeMeaning => $composableBuilder(
    column: $table.codeMeaning,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get employerName => $composableBuilder(
    column: $table.employerName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get departmentName => $composableBuilder(
    column: $table.departmentName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get jobRole => $composableBuilder(
    column: $table.jobRole,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get location => $composableBuilder(
    column: $table.location,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get reportingInstruction => $composableBuilder(
    column: $table.reportingInstruction,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get supervisorName => $composableBuilder(
    column: $table.supervisorName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get supervisorPhone => $composableBuilder(
    column: $table.supervisorPhone,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get contactName => $composableBuilder(
    column: $table.contactName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get contactPhone => $composableBuilder(
    column: $table.contactPhone,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get coworkersJson => $composableBuilder(
    column: $table.coworkersJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get weekdays => $composableBuilder(
    column: $table.weekdays,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get untilDate => $composableBuilder(
    column: $table.untilDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get exceptionDates => $composableBuilder(
    column: $table.exceptionDates,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isDayOff => $composableBuilder(
    column: $table.isDayOff,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get workCategory => $composableBuilder(
    column: $table.workCategory,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get deadlineType => $composableBuilder(
    column: $table.deadlineType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get allDay => $composableBuilder(
    column: $table.allDay,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get importFormat => $composableBuilder(
    column: $table.importFormat,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get importUid => $composableBuilder(
    column: $table.importUid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get importSourceName => $composableBuilder(
    column: $table.importSourceName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get importSourceText => $composableBuilder(
    column: $table.importSourceText,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get importedAt => $composableBuilder(
    column: $table.importedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get reminderMinutesBefore => $composableBuilder(
    column: $table.reminderMinutesBefore,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isCompleted => $composableBuilder(
    column: $table.isCompleted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get actualIntervalsJson => $composableBuilder(
    column: $table.actualIntervalsJson,
    builder: (column) => ColumnOrderings(column),
  );

  $$AcademicTermRowsTableOrderingComposer get academicTermId {
    final $$AcademicTermRowsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.academicTermId,
      referencedTable: $db.academicTermRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AcademicTermRowsTableOrderingComposer(
            $db: $db,
            $table: $db.academicTermRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ScheduleRowsTableAnnotationComposer
    extends Composer<_$ScheduleDatabase, $ScheduleRowsTable> {
  $$ScheduleRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get startDate =>
      $composableBuilder(column: $table.startDate, builder: (column) => column);

  GeneratedColumn<String> get timeZoneId => $composableBuilder(
    column: $table.timeZoneId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get code =>
      $composableBuilder(column: $table.code, builder: (column) => column);

  GeneratedColumn<String> get codeMeaning => $composableBuilder(
    column: $table.codeMeaning,
    builder: (column) => column,
  );

  GeneratedColumn<String> get employerName => $composableBuilder(
    column: $table.employerName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get departmentName => $composableBuilder(
    column: $table.departmentName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get jobRole =>
      $composableBuilder(column: $table.jobRole, builder: (column) => column);

  GeneratedColumn<String> get location =>
      $composableBuilder(column: $table.location, builder: (column) => column);

  GeneratedColumn<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => column);

  GeneratedColumn<String> get reportingInstruction => $composableBuilder(
    column: $table.reportingInstruction,
    builder: (column) => column,
  );

  GeneratedColumn<String> get supervisorName => $composableBuilder(
    column: $table.supervisorName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get supervisorPhone => $composableBuilder(
    column: $table.supervisorPhone,
    builder: (column) => column,
  );

  GeneratedColumn<String> get contactName => $composableBuilder(
    column: $table.contactName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get contactPhone => $composableBuilder(
    column: $table.contactPhone,
    builder: (column) => column,
  );

  GeneratedColumn<String> get coworkersJson => $composableBuilder(
    column: $table.coworkersJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get weekdays =>
      $composableBuilder(column: $table.weekdays, builder: (column) => column);

  GeneratedColumn<String> get untilDate =>
      $composableBuilder(column: $table.untilDate, builder: (column) => column);

  GeneratedColumn<String> get exceptionDates => $composableBuilder(
    column: $table.exceptionDates,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get isDayOff =>
      $composableBuilder(column: $table.isDayOff, builder: (column) => column);

  GeneratedColumn<int> get workCategory => $composableBuilder(
    column: $table.workCategory,
    builder: (column) => column,
  );

  GeneratedColumn<int> get deadlineType => $composableBuilder(
    column: $table.deadlineType,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get allDay =>
      $composableBuilder(column: $table.allDay, builder: (column) => column);

  GeneratedColumn<String> get importFormat => $composableBuilder(
    column: $table.importFormat,
    builder: (column) => column,
  );

  GeneratedColumn<String> get importUid =>
      $composableBuilder(column: $table.importUid, builder: (column) => column);

  GeneratedColumn<String> get importSourceName => $composableBuilder(
    column: $table.importSourceName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get importSourceText => $composableBuilder(
    column: $table.importSourceText,
    builder: (column) => column,
  );

  GeneratedColumn<String> get importedAt => $composableBuilder(
    column: $table.importedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get reminderMinutesBefore => $composableBuilder(
    column: $table.reminderMinutesBefore,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get isCompleted => $composableBuilder(
    column: $table.isCompleted,
    builder: (column) => column,
  );

  GeneratedColumn<String> get actualIntervalsJson => $composableBuilder(
    column: $table.actualIntervalsJson,
    builder: (column) => column,
  );

  $$AcademicTermRowsTableAnnotationComposer get academicTermId {
    final $$AcademicTermRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.academicTermId,
      referencedTable: $db.academicTermRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AcademicTermRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.academicTermRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> intervalRowsRefs<T extends Object>(
    Expression<T> Function($$IntervalRowsTableAnnotationComposer a) f,
  ) {
    final $$IntervalRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.intervalRows,
      getReferencedColumn: (t) => t.itemId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$IntervalRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.intervalRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> workOvertimeRowsRefs<T extends Object>(
    Expression<T> Function($$WorkOvertimeRowsTableAnnotationComposer a) f,
  ) {
    final $$WorkOvertimeRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.workOvertimeRows,
      getReferencedColumn: (t) => t.shiftItemId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WorkOvertimeRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.workOvertimeRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> workFinishTimeCorrectionRowsRefs<T extends Object>(
    Expression<T> Function(
      $$WorkFinishTimeCorrectionRowsTableAnnotationComposer a,
    )
    f,
  ) {
    final $$WorkFinishTimeCorrectionRowsTableAnnotationComposer composer =
        $composerBuilder(
          composer: this,
          getCurrentColumn: (t) => t.id,
          referencedTable: $db.workFinishTimeCorrectionRows,
          getReferencedColumn: (t) => t.shiftItemId,
          builder:
              (
                joinBuilder, {
                $addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer,
              }) => $$WorkFinishTimeCorrectionRowsTableAnnotationComposer(
                $db: $db,
                $table: $db.workFinishTimeCorrectionRows,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer:
                    $removeJoinBuilderFromRootComposer,
              ),
        );
    return f(composer);
  }

  Expression<T> workOccurrenceCoworkerRowsRefs<T extends Object>(
    Expression<T> Function(
      $$WorkOccurrenceCoworkerRowsTableAnnotationComposer a,
    )
    f,
  ) {
    final $$WorkOccurrenceCoworkerRowsTableAnnotationComposer composer =
        $composerBuilder(
          composer: this,
          getCurrentColumn: (t) => t.id,
          referencedTable: $db.workOccurrenceCoworkerRows,
          getReferencedColumn: (t) => t.shiftItemId,
          builder:
              (
                joinBuilder, {
                $addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer,
              }) => $$WorkOccurrenceCoworkerRowsTableAnnotationComposer(
                $db: $db,
                $table: $db.workOccurrenceCoworkerRows,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer:
                    $removeJoinBuilderFromRootComposer,
              ),
        );
    return f(composer);
  }

  Expression<T> workSessionRowsRefs<T extends Object>(
    Expression<T> Function($$WorkSessionRowsTableAnnotationComposer a) f,
  ) {
    final $$WorkSessionRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.workSessionRows,
      getReferencedColumn: (t) => t.scheduleItemId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WorkSessionRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.workSessionRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ScheduleRowsTableTableManager
    extends
        RootTableManager<
          _$ScheduleDatabase,
          $ScheduleRowsTable,
          ScheduleRow,
          $$ScheduleRowsTableFilterComposer,
          $$ScheduleRowsTableOrderingComposer,
          $$ScheduleRowsTableAnnotationComposer,
          $$ScheduleRowsTableCreateCompanionBuilder,
          $$ScheduleRowsTableUpdateCompanionBuilder,
          (ScheduleRow, $$ScheduleRowsTableReferences),
          ScheduleRow,
          PrefetchHooks Function({
            bool academicTermId,
            bool intervalRowsRefs,
            bool workOvertimeRowsRefs,
            bool workFinishTimeCorrectionRowsRefs,
            bool workOccurrenceCoworkerRowsRefs,
            bool workSessionRowsRefs,
          })
        > {
  $$ScheduleRowsTableTableManager(
    _$ScheduleDatabase db,
    $ScheduleRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ScheduleRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ScheduleRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ScheduleRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<int> kind = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> startDate = const Value.absent(),
                Value<String?> timeZoneId = const Value.absent(),
                Value<String?> code = const Value.absent(),
                Value<String?> codeMeaning = const Value.absent(),
                Value<String?> employerName = const Value.absent(),
                Value<String?> departmentName = const Value.absent(),
                Value<String?> jobRole = const Value.absent(),
                Value<String?> location = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<String?> reportingInstruction = const Value.absent(),
                Value<String?> supervisorName = const Value.absent(),
                Value<String?> supervisorPhone = const Value.absent(),
                Value<String?> contactName = const Value.absent(),
                Value<String?> contactPhone = const Value.absent(),
                Value<String> coworkersJson = const Value.absent(),
                Value<String?> academicTermId = const Value.absent(),
                Value<String?> weekdays = const Value.absent(),
                Value<String?> untilDate = const Value.absent(),
                Value<String?> exceptionDates = const Value.absent(),
                Value<bool> isDayOff = const Value.absent(),
                Value<int?> workCategory = const Value.absent(),
                Value<int?> deadlineType = const Value.absent(),
                Value<bool> allDay = const Value.absent(),
                Value<String?> importFormat = const Value.absent(),
                Value<String?> importUid = const Value.absent(),
                Value<String?> importSourceName = const Value.absent(),
                Value<String?> importSourceText = const Value.absent(),
                Value<String?> importedAt = const Value.absent(),
                Value<int?> reminderMinutesBefore = const Value.absent(),
                Value<bool> isCompleted = const Value.absent(),
                Value<String?> actualIntervalsJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ScheduleRowsCompanion(
                id: id,
                kind: kind,
                title: title,
                startDate: startDate,
                timeZoneId: timeZoneId,
                code: code,
                codeMeaning: codeMeaning,
                employerName: employerName,
                departmentName: departmentName,
                jobRole: jobRole,
                location: location,
                notes: notes,
                reportingInstruction: reportingInstruction,
                supervisorName: supervisorName,
                supervisorPhone: supervisorPhone,
                contactName: contactName,
                contactPhone: contactPhone,
                coworkersJson: coworkersJson,
                academicTermId: academicTermId,
                weekdays: weekdays,
                untilDate: untilDate,
                exceptionDates: exceptionDates,
                isDayOff: isDayOff,
                workCategory: workCategory,
                deadlineType: deadlineType,
                allDay: allDay,
                importFormat: importFormat,
                importUid: importUid,
                importSourceName: importSourceName,
                importSourceText: importSourceText,
                importedAt: importedAt,
                reminderMinutesBefore: reminderMinutesBefore,
                isCompleted: isCompleted,
                actualIntervalsJson: actualIntervalsJson,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required int kind,
                required String title,
                required String startDate,
                Value<String?> timeZoneId = const Value.absent(),
                Value<String?> code = const Value.absent(),
                Value<String?> codeMeaning = const Value.absent(),
                Value<String?> employerName = const Value.absent(),
                Value<String?> departmentName = const Value.absent(),
                Value<String?> jobRole = const Value.absent(),
                Value<String?> location = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<String?> reportingInstruction = const Value.absent(),
                Value<String?> supervisorName = const Value.absent(),
                Value<String?> supervisorPhone = const Value.absent(),
                Value<String?> contactName = const Value.absent(),
                Value<String?> contactPhone = const Value.absent(),
                Value<String> coworkersJson = const Value.absent(),
                Value<String?> academicTermId = const Value.absent(),
                Value<String?> weekdays = const Value.absent(),
                Value<String?> untilDate = const Value.absent(),
                Value<String?> exceptionDates = const Value.absent(),
                Value<bool> isDayOff = const Value.absent(),
                Value<int?> workCategory = const Value.absent(),
                Value<int?> deadlineType = const Value.absent(),
                Value<bool> allDay = const Value.absent(),
                Value<String?> importFormat = const Value.absent(),
                Value<String?> importUid = const Value.absent(),
                Value<String?> importSourceName = const Value.absent(),
                Value<String?> importSourceText = const Value.absent(),
                Value<String?> importedAt = const Value.absent(),
                Value<int?> reminderMinutesBefore = const Value.absent(),
                Value<bool> isCompleted = const Value.absent(),
                Value<String?> actualIntervalsJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ScheduleRowsCompanion.insert(
                id: id,
                kind: kind,
                title: title,
                startDate: startDate,
                timeZoneId: timeZoneId,
                code: code,
                codeMeaning: codeMeaning,
                employerName: employerName,
                departmentName: departmentName,
                jobRole: jobRole,
                location: location,
                notes: notes,
                reportingInstruction: reportingInstruction,
                supervisorName: supervisorName,
                supervisorPhone: supervisorPhone,
                contactName: contactName,
                contactPhone: contactPhone,
                coworkersJson: coworkersJson,
                academicTermId: academicTermId,
                weekdays: weekdays,
                untilDate: untilDate,
                exceptionDates: exceptionDates,
                isDayOff: isDayOff,
                workCategory: workCategory,
                deadlineType: deadlineType,
                allDay: allDay,
                importFormat: importFormat,
                importUid: importUid,
                importSourceName: importSourceName,
                importSourceText: importSourceText,
                importedAt: importedAt,
                reminderMinutesBefore: reminderMinutesBefore,
                isCompleted: isCompleted,
                actualIntervalsJson: actualIntervalsJson,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ScheduleRowsTable, ScheduleRow>(table),
                  $$ScheduleRowsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({
                academicTermId = false,
                intervalRowsRefs = false,
                workOvertimeRowsRefs = false,
                workFinishTimeCorrectionRowsRefs = false,
                workOccurrenceCoworkerRowsRefs = false,
                workSessionRowsRefs = false,
              }) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (intervalRowsRefs) db.intervalRows,
                    if (workOvertimeRowsRefs) db.workOvertimeRows,
                    if (workFinishTimeCorrectionRowsRefs)
                      db.workFinishTimeCorrectionRows,
                    if (workOccurrenceCoworkerRowsRefs)
                      db.workOccurrenceCoworkerRows,
                    if (workSessionRowsRefs) db.workSessionRows,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (academicTermId) {
                          state = state.withJoin(
                            currentTable: table,
                            currentColumn: table.academicTermId,
                            referencedTable: $$ScheduleRowsTableReferences
                                ._academicTermIdTable(db),
                            referencedColumn: $$ScheduleRowsTableReferences
                                ._academicTermIdTable(db)
                                .id,
                          ) as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (intervalRowsRefs)
                        await $_getPrefetchedDataByColumns<
                          ScheduleRow,
                          $ScheduleRowsTable,
                          IntervalRow,
                          $IntervalRowsTable
                        >(
                          currentTable: table,
                          referencedTable: $$ScheduleRowsTableReferences
                              ._intervalRowsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$ScheduleRowsTableReferences(
                                db,
                                table,
                                p0,
                              ).intervalRowsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'item_id',
                          typedResults: items,
                        ),
                      if (workOvertimeRowsRefs)
                        await $_getPrefetchedDataByColumns<
                          ScheduleRow,
                          $ScheduleRowsTable,
                          WorkOvertimeRow,
                          $WorkOvertimeRowsTable
                        >(
                          currentTable: table,
                          referencedTable: $$ScheduleRowsTableReferences
                              ._workOvertimeRowsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$ScheduleRowsTableReferences(
                                db,
                                table,
                                p0,
                              ).workOvertimeRowsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'shift_item_id',
                          typedResults: items,
                        ),
                      if (workFinishTimeCorrectionRowsRefs)
                        await $_getPrefetchedDataByColumns<
                          ScheduleRow,
                          $ScheduleRowsTable,
                          WorkFinishTimeCorrectionRow,
                          $WorkFinishTimeCorrectionRowsTable
                        >(
                          currentTable: table,
                          referencedTable: $$ScheduleRowsTableReferences
                              ._workFinishTimeCorrectionRowsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$ScheduleRowsTableReferences(
                                db,
                                table,
                                p0,
                              ).workFinishTimeCorrectionRowsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'shift_item_id',
                          typedResults: items,
                        ),
                      if (workOccurrenceCoworkerRowsRefs)
                        await $_getPrefetchedDataByColumns<
                          ScheduleRow,
                          $ScheduleRowsTable,
                          WorkOccurrenceCoworkerRow,
                          $WorkOccurrenceCoworkerRowsTable
                        >(
                          currentTable: table,
                          referencedTable: $$ScheduleRowsTableReferences
                              ._workOccurrenceCoworkerRowsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$ScheduleRowsTableReferences(
                                db,
                                table,
                                p0,
                              ).workOccurrenceCoworkerRowsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'shift_item_id',
                          typedResults: items,
                        ),
                      if (workSessionRowsRefs)
                        await $_getPrefetchedDataByColumns<
                          ScheduleRow,
                          $ScheduleRowsTable,
                          WorkSessionRow,
                          $WorkSessionRowsTable
                        >(
                          currentTable: table,
                          referencedTable: $$ScheduleRowsTableReferences
                              ._workSessionRowsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$ScheduleRowsTableReferences(
                                db,
                                table,
                                p0,
                              ).workSessionRowsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'schedule_item_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$ScheduleRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$ScheduleDatabase,
      $ScheduleRowsTable,
      ScheduleRow,
      $$ScheduleRowsTableFilterComposer,
      $$ScheduleRowsTableOrderingComposer,
      $$ScheduleRowsTableAnnotationComposer,
      $$ScheduleRowsTableCreateCompanionBuilder,
      $$ScheduleRowsTableUpdateCompanionBuilder,
      (ScheduleRow, $$ScheduleRowsTableReferences),
      ScheduleRow,
      PrefetchHooks Function({
        bool academicTermId,
        bool intervalRowsRefs,
        bool workOvertimeRowsRefs,
        bool workFinishTimeCorrectionRowsRefs,
        bool workOccurrenceCoworkerRowsRefs,
        bool workSessionRowsRefs,
      })
    >;
typedef $$IntervalRowsTableCreateCompanionBuilder =
    IntervalRowsCompanion Function({
      Value<int> rowId,
      required String itemId,
      required int startDayOffset,
      required int startMinute,
      required int endDayOffset,
      required int endMinute,
      Value<String?> startFoldChoice,
      Value<String?> endFoldChoice,
    });
typedef $$IntervalRowsTableUpdateCompanionBuilder =
    IntervalRowsCompanion Function({
      Value<int> rowId,
      Value<String> itemId,
      Value<int> startDayOffset,
      Value<int> startMinute,
      Value<int> endDayOffset,
      Value<int> endMinute,
      Value<String?> startFoldChoice,
      Value<String?> endFoldChoice,
    });

final class $$IntervalRowsTableReferences
    extends
        BaseReferences<_$ScheduleDatabase, $IntervalRowsTable, IntervalRow> {
  $$IntervalRowsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ScheduleRowsTable _itemIdTable(_$ScheduleDatabase db) =>
      db.scheduleRows.createAlias('interval_rows__item_id__schedule_rows__id');

  $$ScheduleRowsTableProcessedTableManager get itemId {
    final $_column = $_itemColumn<String>('item_id')!;

    final manager = $$ScheduleRowsTableTableManager(
      $_db,
      $_db.scheduleRows,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_itemIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$IntervalRowsTableFilterComposer
    extends Composer<_$ScheduleDatabase, $IntervalRowsTable> {
  $$IntervalRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get rowId => $composableBuilder(
    column: $table.rowId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startDayOffset => $composableBuilder(
    column: $table.startDayOffset,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startMinute => $composableBuilder(
    column: $table.startMinute,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get endDayOffset => $composableBuilder(
    column: $table.endDayOffset,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get endMinute => $composableBuilder(
    column: $table.endMinute,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get startFoldChoice => $composableBuilder(
    column: $table.startFoldChoice,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get endFoldChoice => $composableBuilder(
    column: $table.endFoldChoice,
    builder: (column) => ColumnFilters(column),
  );

  $$ScheduleRowsTableFilterComposer get itemId {
    final $$ScheduleRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.itemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableFilterComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$IntervalRowsTableOrderingComposer
    extends Composer<_$ScheduleDatabase, $IntervalRowsTable> {
  $$IntervalRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get rowId => $composableBuilder(
    column: $table.rowId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startDayOffset => $composableBuilder(
    column: $table.startDayOffset,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startMinute => $composableBuilder(
    column: $table.startMinute,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get endDayOffset => $composableBuilder(
    column: $table.endDayOffset,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get endMinute => $composableBuilder(
    column: $table.endMinute,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get startFoldChoice => $composableBuilder(
    column: $table.startFoldChoice,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get endFoldChoice => $composableBuilder(
    column: $table.endFoldChoice,
    builder: (column) => ColumnOrderings(column),
  );

  $$ScheduleRowsTableOrderingComposer get itemId {
    final $$ScheduleRowsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.itemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableOrderingComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$IntervalRowsTableAnnotationComposer
    extends Composer<_$ScheduleDatabase, $IntervalRowsTable> {
  $$IntervalRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get rowId =>
      $composableBuilder(column: $table.rowId, builder: (column) => column);

  GeneratedColumn<int> get startDayOffset => $composableBuilder(
    column: $table.startDayOffset,
    builder: (column) => column,
  );

  GeneratedColumn<int> get startMinute => $composableBuilder(
    column: $table.startMinute,
    builder: (column) => column,
  );

  GeneratedColumn<int> get endDayOffset => $composableBuilder(
    column: $table.endDayOffset,
    builder: (column) => column,
  );

  GeneratedColumn<int> get endMinute =>
      $composableBuilder(column: $table.endMinute, builder: (column) => column);

  GeneratedColumn<String> get startFoldChoice => $composableBuilder(
    column: $table.startFoldChoice,
    builder: (column) => column,
  );

  GeneratedColumn<String> get endFoldChoice => $composableBuilder(
    column: $table.endFoldChoice,
    builder: (column) => column,
  );

  $$ScheduleRowsTableAnnotationComposer get itemId {
    final $$ScheduleRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.itemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$IntervalRowsTableTableManager
    extends
        RootTableManager<
          _$ScheduleDatabase,
          $IntervalRowsTable,
          IntervalRow,
          $$IntervalRowsTableFilterComposer,
          $$IntervalRowsTableOrderingComposer,
          $$IntervalRowsTableAnnotationComposer,
          $$IntervalRowsTableCreateCompanionBuilder,
          $$IntervalRowsTableUpdateCompanionBuilder,
          (IntervalRow, $$IntervalRowsTableReferences),
          IntervalRow,
          PrefetchHooks Function({bool itemId})
        > {
  $$IntervalRowsTableTableManager(
    _$ScheduleDatabase db,
    $IntervalRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$IntervalRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$IntervalRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$IntervalRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> rowId = const Value.absent(),
                Value<String> itemId = const Value.absent(),
                Value<int> startDayOffset = const Value.absent(),
                Value<int> startMinute = const Value.absent(),
                Value<int> endDayOffset = const Value.absent(),
                Value<int> endMinute = const Value.absent(),
                Value<String?> startFoldChoice = const Value.absent(),
                Value<String?> endFoldChoice = const Value.absent(),
              }) => IntervalRowsCompanion(
                rowId: rowId,
                itemId: itemId,
                startDayOffset: startDayOffset,
                startMinute: startMinute,
                endDayOffset: endDayOffset,
                endMinute: endMinute,
                startFoldChoice: startFoldChoice,
                endFoldChoice: endFoldChoice,
              ),
          createCompanionCallback:
              ({
                Value<int> rowId = const Value.absent(),
                required String itemId,
                required int startDayOffset,
                required int startMinute,
                required int endDayOffset,
                required int endMinute,
                Value<String?> startFoldChoice = const Value.absent(),
                Value<String?> endFoldChoice = const Value.absent(),
              }) => IntervalRowsCompanion.insert(
                rowId: rowId,
                itemId: itemId,
                startDayOffset: startDayOffset,
                startMinute: startMinute,
                endDayOffset: endDayOffset,
                endMinute: endMinute,
                startFoldChoice: startFoldChoice,
                endFoldChoice: endFoldChoice,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$IntervalRowsTable, IntervalRow>(table),
                  $$IntervalRowsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({itemId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (itemId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.itemId,
                        referencedTable: $$IntervalRowsTableReferences
                            ._itemIdTable(db),
                        referencedColumn: $$IntervalRowsTableReferences
                            ._itemIdTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$IntervalRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$ScheduleDatabase,
      $IntervalRowsTable,
      IntervalRow,
      $$IntervalRowsTableFilterComposer,
      $$IntervalRowsTableOrderingComposer,
      $$IntervalRowsTableAnnotationComposer,
      $$IntervalRowsTableCreateCompanionBuilder,
      $$IntervalRowsTableUpdateCompanionBuilder,
      (IntervalRow, $$IntervalRowsTableReferences),
      IntervalRow,
      PrefetchHooks Function({bool itemId})
    >;
typedef $$PreferenceRowsTableCreateCompanionBuilder =
    PreferenceRowsCompanion Function({
      required String key,
      required String value,
      Value<int> rowid,
    });
typedef $$PreferenceRowsTableUpdateCompanionBuilder =
    PreferenceRowsCompanion Function({
      Value<String> key,
      Value<String> value,
      Value<int> rowid,
    });

class $$PreferenceRowsTableFilterComposer
    extends Composer<_$ScheduleDatabase, $PreferenceRowsTable> {
  $$PreferenceRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PreferenceRowsTableOrderingComposer
    extends Composer<_$ScheduleDatabase, $PreferenceRowsTable> {
  $$PreferenceRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PreferenceRowsTableAnnotationComposer
    extends Composer<_$ScheduleDatabase, $PreferenceRowsTable> {
  $$PreferenceRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$PreferenceRowsTableTableManager
    extends
        RootTableManager<
          _$ScheduleDatabase,
          $PreferenceRowsTable,
          PreferenceRow,
          $$PreferenceRowsTableFilterComposer,
          $$PreferenceRowsTableOrderingComposer,
          $$PreferenceRowsTableAnnotationComposer,
          $$PreferenceRowsTableCreateCompanionBuilder,
          $$PreferenceRowsTableUpdateCompanionBuilder,
          (
            PreferenceRow,
            BaseReferences<
              _$ScheduleDatabase,
              $PreferenceRowsTable,
              PreferenceRow
            >,
          ),
          PreferenceRow,
          PrefetchHooks Function()
        > {
  $$PreferenceRowsTableTableManager(
    _$ScheduleDatabase db,
    $PreferenceRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PreferenceRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PreferenceRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PreferenceRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> key = const Value.absent(),
            Value<String> value = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => PreferenceRowsCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback:
              ({
                required String key,
                required String value,
                Value<int> rowid = const Value.absent(),
              }) => PreferenceRowsCompanion.insert(
                key: key,
                value: value,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PreferenceRowsTable, PreferenceRow>(table),
                  BaseReferences<
                    _$ScheduleDatabase,
                    $PreferenceRowsTable,
                    PreferenceRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PreferenceRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$ScheduleDatabase,
      $PreferenceRowsTable,
      PreferenceRow,
      $$PreferenceRowsTableFilterComposer,
      $$PreferenceRowsTableOrderingComposer,
      $$PreferenceRowsTableAnnotationComposer,
      $$PreferenceRowsTableCreateCompanionBuilder,
      $$PreferenceRowsTableUpdateCompanionBuilder,
      (
        PreferenceRow,
        BaseReferences<_$ScheduleDatabase, $PreferenceRowsTable, PreferenceRow>,
      ),
      PreferenceRow,
      PrefetchHooks Function()
    >;
typedef $$WorkCodeLegendRowsTableCreateCompanionBuilder =
    WorkCodeLegendRowsCompanion Function({
      required String id,
      required String employer,
      required String code,
      required String meaning,
      Value<int?> startMinute,
      Value<int?> endMinute,
      Value<String> flightIdsJson,
      Value<String> timeWindowsJson,
      Value<String?> effectiveStartDate,
      Value<String?> effectiveEndDate,
      Value<int> rowid,
    });
typedef $$WorkCodeLegendRowsTableUpdateCompanionBuilder =
    WorkCodeLegendRowsCompanion Function({
      Value<String> id,
      Value<String> employer,
      Value<String> code,
      Value<String> meaning,
      Value<int?> startMinute,
      Value<int?> endMinute,
      Value<String> flightIdsJson,
      Value<String> timeWindowsJson,
      Value<String?> effectiveStartDate,
      Value<String?> effectiveEndDate,
      Value<int> rowid,
    });

class $$WorkCodeLegendRowsTableFilterComposer
    extends Composer<_$ScheduleDatabase, $WorkCodeLegendRowsTable> {
  $$WorkCodeLegendRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get employer => $composableBuilder(
    column: $table.employer,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get code => $composableBuilder(
    column: $table.code,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get meaning => $composableBuilder(
    column: $table.meaning,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startMinute => $composableBuilder(
    column: $table.startMinute,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get endMinute => $composableBuilder(
    column: $table.endMinute,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get flightIdsJson => $composableBuilder(
    column: $table.flightIdsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get timeWindowsJson => $composableBuilder(
    column: $table.timeWindowsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get effectiveStartDate => $composableBuilder(
    column: $table.effectiveStartDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get effectiveEndDate => $composableBuilder(
    column: $table.effectiveEndDate,
    builder: (column) => ColumnFilters(column),
  );
}

class $$WorkCodeLegendRowsTableOrderingComposer
    extends Composer<_$ScheduleDatabase, $WorkCodeLegendRowsTable> {
  $$WorkCodeLegendRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get employer => $composableBuilder(
    column: $table.employer,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get code => $composableBuilder(
    column: $table.code,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get meaning => $composableBuilder(
    column: $table.meaning,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startMinute => $composableBuilder(
    column: $table.startMinute,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get endMinute => $composableBuilder(
    column: $table.endMinute,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get flightIdsJson => $composableBuilder(
    column: $table.flightIdsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get timeWindowsJson => $composableBuilder(
    column: $table.timeWindowsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get effectiveStartDate => $composableBuilder(
    column: $table.effectiveStartDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get effectiveEndDate => $composableBuilder(
    column: $table.effectiveEndDate,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$WorkCodeLegendRowsTableAnnotationComposer
    extends Composer<_$ScheduleDatabase, $WorkCodeLegendRowsTable> {
  $$WorkCodeLegendRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get employer =>
      $composableBuilder(column: $table.employer, builder: (column) => column);

  GeneratedColumn<String> get code =>
      $composableBuilder(column: $table.code, builder: (column) => column);

  GeneratedColumn<String> get meaning =>
      $composableBuilder(column: $table.meaning, builder: (column) => column);

  GeneratedColumn<int> get startMinute => $composableBuilder(
    column: $table.startMinute,
    builder: (column) => column,
  );

  GeneratedColumn<int> get endMinute =>
      $composableBuilder(column: $table.endMinute, builder: (column) => column);

  GeneratedColumn<String> get flightIdsJson => $composableBuilder(
    column: $table.flightIdsJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get timeWindowsJson => $composableBuilder(
    column: $table.timeWindowsJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get effectiveStartDate => $composableBuilder(
    column: $table.effectiveStartDate,
    builder: (column) => column,
  );

  GeneratedColumn<String> get effectiveEndDate => $composableBuilder(
    column: $table.effectiveEndDate,
    builder: (column) => column,
  );
}

class $$WorkCodeLegendRowsTableTableManager
    extends
        RootTableManager<
          _$ScheduleDatabase,
          $WorkCodeLegendRowsTable,
          WorkCodeLegendRow,
          $$WorkCodeLegendRowsTableFilterComposer,
          $$WorkCodeLegendRowsTableOrderingComposer,
          $$WorkCodeLegendRowsTableAnnotationComposer,
          $$WorkCodeLegendRowsTableCreateCompanionBuilder,
          $$WorkCodeLegendRowsTableUpdateCompanionBuilder,
          (
            WorkCodeLegendRow,
            BaseReferences<
              _$ScheduleDatabase,
              $WorkCodeLegendRowsTable,
              WorkCodeLegendRow
            >,
          ),
          WorkCodeLegendRow,
          PrefetchHooks Function()
        > {
  $$WorkCodeLegendRowsTableTableManager(
    _$ScheduleDatabase db,
    $WorkCodeLegendRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WorkCodeLegendRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WorkCodeLegendRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WorkCodeLegendRowsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> employer = const Value.absent(),
                Value<String> code = const Value.absent(),
                Value<String> meaning = const Value.absent(),
                Value<int?> startMinute = const Value.absent(),
                Value<int?> endMinute = const Value.absent(),
                Value<String> flightIdsJson = const Value.absent(),
                Value<String> timeWindowsJson = const Value.absent(),
                Value<String?> effectiveStartDate = const Value.absent(),
                Value<String?> effectiveEndDate = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => WorkCodeLegendRowsCompanion(
                id: id,
                employer: employer,
                code: code,
                meaning: meaning,
                startMinute: startMinute,
                endMinute: endMinute,
                flightIdsJson: flightIdsJson,
                timeWindowsJson: timeWindowsJson,
                effectiveStartDate: effectiveStartDate,
                effectiveEndDate: effectiveEndDate,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String employer,
                required String code,
                required String meaning,
                Value<int?> startMinute = const Value.absent(),
                Value<int?> endMinute = const Value.absent(),
                Value<String> flightIdsJson = const Value.absent(),
                Value<String> timeWindowsJson = const Value.absent(),
                Value<String?> effectiveStartDate = const Value.absent(),
                Value<String?> effectiveEndDate = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => WorkCodeLegendRowsCompanion.insert(
                id: id,
                employer: employer,
                code: code,
                meaning: meaning,
                startMinute: startMinute,
                endMinute: endMinute,
                flightIdsJson: flightIdsJson,
                timeWindowsJson: timeWindowsJson,
                effectiveStartDate: effectiveStartDate,
                effectiveEndDate: effectiveEndDate,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$WorkCodeLegendRowsTable, WorkCodeLegendRow>(
                    table,
                  ),
                  BaseReferences<
                    _$ScheduleDatabase,
                    $WorkCodeLegendRowsTable,
                    WorkCodeLegendRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$WorkCodeLegendRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$ScheduleDatabase,
      $WorkCodeLegendRowsTable,
      WorkCodeLegendRow,
      $$WorkCodeLegendRowsTableFilterComposer,
      $$WorkCodeLegendRowsTableOrderingComposer,
      $$WorkCodeLegendRowsTableAnnotationComposer,
      $$WorkCodeLegendRowsTableCreateCompanionBuilder,
      $$WorkCodeLegendRowsTableUpdateCompanionBuilder,
      (
        WorkCodeLegendRow,
        BaseReferences<
          _$ScheduleDatabase,
          $WorkCodeLegendRowsTable,
          WorkCodeLegendRow
        >,
      ),
      WorkCodeLegendRow,
      PrefetchHooks Function()
    >;
typedef $$ScheduleImportHistoryRowsTableCreateCompanionBuilder =
    ScheduleImportHistoryRowsCompanion Function({
      Value<int> id,
      required String sourceType,
      required String importedAt,
      required String parserVersion,
      required int proposedCount,
      required int acceptedCount,
      required int rejectedCount,
      required int skippedCount,
      required int warningsCount,
    });
typedef $$ScheduleImportHistoryRowsTableUpdateCompanionBuilder =
    ScheduleImportHistoryRowsCompanion Function({
      Value<int> id,
      Value<String> sourceType,
      Value<String> importedAt,
      Value<String> parserVersion,
      Value<int> proposedCount,
      Value<int> acceptedCount,
      Value<int> rejectedCount,
      Value<int> skippedCount,
      Value<int> warningsCount,
    });

class $$ScheduleImportHistoryRowsTableFilterComposer
    extends Composer<_$ScheduleDatabase, $ScheduleImportHistoryRowsTable> {
  $$ScheduleImportHistoryRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sourceType => $composableBuilder(
    column: $table.sourceType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get importedAt => $composableBuilder(
    column: $table.importedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get parserVersion => $composableBuilder(
    column: $table.parserVersion,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get proposedCount => $composableBuilder(
    column: $table.proposedCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get acceptedCount => $composableBuilder(
    column: $table.acceptedCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get rejectedCount => $composableBuilder(
    column: $table.rejectedCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get skippedCount => $composableBuilder(
    column: $table.skippedCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get warningsCount => $composableBuilder(
    column: $table.warningsCount,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ScheduleImportHistoryRowsTableOrderingComposer
    extends Composer<_$ScheduleDatabase, $ScheduleImportHistoryRowsTable> {
  $$ScheduleImportHistoryRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceType => $composableBuilder(
    column: $table.sourceType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get importedAt => $composableBuilder(
    column: $table.importedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get parserVersion => $composableBuilder(
    column: $table.parserVersion,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get proposedCount => $composableBuilder(
    column: $table.proposedCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get acceptedCount => $composableBuilder(
    column: $table.acceptedCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get rejectedCount => $composableBuilder(
    column: $table.rejectedCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get skippedCount => $composableBuilder(
    column: $table.skippedCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get warningsCount => $composableBuilder(
    column: $table.warningsCount,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ScheduleImportHistoryRowsTableAnnotationComposer
    extends Composer<_$ScheduleDatabase, $ScheduleImportHistoryRowsTable> {
  $$ScheduleImportHistoryRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get sourceType => $composableBuilder(
    column: $table.sourceType,
    builder: (column) => column,
  );

  GeneratedColumn<String> get importedAt => $composableBuilder(
    column: $table.importedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get parserVersion => $composableBuilder(
    column: $table.parserVersion,
    builder: (column) => column,
  );

  GeneratedColumn<int> get proposedCount => $composableBuilder(
    column: $table.proposedCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get acceptedCount => $composableBuilder(
    column: $table.acceptedCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get rejectedCount => $composableBuilder(
    column: $table.rejectedCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get skippedCount => $composableBuilder(
    column: $table.skippedCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get warningsCount => $composableBuilder(
    column: $table.warningsCount,
    builder: (column) => column,
  );
}

class $$ScheduleImportHistoryRowsTableTableManager
    extends
        RootTableManager<
          _$ScheduleDatabase,
          $ScheduleImportHistoryRowsTable,
          ScheduleImportHistoryRow,
          $$ScheduleImportHistoryRowsTableFilterComposer,
          $$ScheduleImportHistoryRowsTableOrderingComposer,
          $$ScheduleImportHistoryRowsTableAnnotationComposer,
          $$ScheduleImportHistoryRowsTableCreateCompanionBuilder,
          $$ScheduleImportHistoryRowsTableUpdateCompanionBuilder,
          (
            ScheduleImportHistoryRow,
            BaseReferences<
              _$ScheduleDatabase,
              $ScheduleImportHistoryRowsTable,
              ScheduleImportHistoryRow
            >,
          ),
          ScheduleImportHistoryRow,
          PrefetchHooks Function()
        > {
  $$ScheduleImportHistoryRowsTableTableManager(
    _$ScheduleDatabase db,
    $ScheduleImportHistoryRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ScheduleImportHistoryRowsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$ScheduleImportHistoryRowsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$ScheduleImportHistoryRowsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> sourceType = const Value.absent(),
                Value<String> importedAt = const Value.absent(),
                Value<String> parserVersion = const Value.absent(),
                Value<int> proposedCount = const Value.absent(),
                Value<int> acceptedCount = const Value.absent(),
                Value<int> rejectedCount = const Value.absent(),
                Value<int> skippedCount = const Value.absent(),
                Value<int> warningsCount = const Value.absent(),
              }) => ScheduleImportHistoryRowsCompanion(
                id: id,
                sourceType: sourceType,
                importedAt: importedAt,
                parserVersion: parserVersion,
                proposedCount: proposedCount,
                acceptedCount: acceptedCount,
                rejectedCount: rejectedCount,
                skippedCount: skippedCount,
                warningsCount: warningsCount,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String sourceType,
                required String importedAt,
                required String parserVersion,
                required int proposedCount,
                required int acceptedCount,
                required int rejectedCount,
                required int skippedCount,
                required int warningsCount,
              }) => ScheduleImportHistoryRowsCompanion.insert(
                id: id,
                sourceType: sourceType,
                importedAt: importedAt,
                parserVersion: parserVersion,
                proposedCount: proposedCount,
                acceptedCount: acceptedCount,
                rejectedCount: rejectedCount,
                skippedCount: skippedCount,
                warningsCount: warningsCount,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $ScheduleImportHistoryRowsTable,
                    ScheduleImportHistoryRow
                  >(table),
                  BaseReferences<
                    _$ScheduleDatabase,
                    $ScheduleImportHistoryRowsTable,
                    ScheduleImportHistoryRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ScheduleImportHistoryRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$ScheduleDatabase,
      $ScheduleImportHistoryRowsTable,
      ScheduleImportHistoryRow,
      $$ScheduleImportHistoryRowsTableFilterComposer,
      $$ScheduleImportHistoryRowsTableOrderingComposer,
      $$ScheduleImportHistoryRowsTableAnnotationComposer,
      $$ScheduleImportHistoryRowsTableCreateCompanionBuilder,
      $$ScheduleImportHistoryRowsTableUpdateCompanionBuilder,
      (
        ScheduleImportHistoryRow,
        BaseReferences<
          _$ScheduleDatabase,
          $ScheduleImportHistoryRowsTable,
          ScheduleImportHistoryRow
        >,
      ),
      ScheduleImportHistoryRow,
      PrefetchHooks Function()
    >;
typedef $$SupervisorProfileRowsTableCreateCompanionBuilder =
    SupervisorProfileRowsCompanion Function({
      required String id,
      required String name,
      required String type,
      Value<String?> phone,
      Value<String?> notes,
      Value<int> rowid,
    });
typedef $$SupervisorProfileRowsTableUpdateCompanionBuilder =
    SupervisorProfileRowsCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<String> type,
      Value<String?> phone,
      Value<String?> notes,
      Value<int> rowid,
    });

class $$SupervisorProfileRowsTableFilterComposer
    extends Composer<_$ScheduleDatabase, $SupervisorProfileRowsTable> {
  $$SupervisorProfileRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get phone => $composableBuilder(
    column: $table.phone,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SupervisorProfileRowsTableOrderingComposer
    extends Composer<_$ScheduleDatabase, $SupervisorProfileRowsTable> {
  $$SupervisorProfileRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get phone => $composableBuilder(
    column: $table.phone,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SupervisorProfileRowsTableAnnotationComposer
    extends Composer<_$ScheduleDatabase, $SupervisorProfileRowsTable> {
  $$SupervisorProfileRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<String> get phone =>
      $composableBuilder(column: $table.phone, builder: (column) => column);

  GeneratedColumn<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => column);
}

class $$SupervisorProfileRowsTableTableManager
    extends
        RootTableManager<
          _$ScheduleDatabase,
          $SupervisorProfileRowsTable,
          SupervisorProfileRow,
          $$SupervisorProfileRowsTableFilterComposer,
          $$SupervisorProfileRowsTableOrderingComposer,
          $$SupervisorProfileRowsTableAnnotationComposer,
          $$SupervisorProfileRowsTableCreateCompanionBuilder,
          $$SupervisorProfileRowsTableUpdateCompanionBuilder,
          (
            SupervisorProfileRow,
            BaseReferences<
              _$ScheduleDatabase,
              $SupervisorProfileRowsTable,
              SupervisorProfileRow
            >,
          ),
          SupervisorProfileRow,
          PrefetchHooks Function()
        > {
  $$SupervisorProfileRowsTableTableManager(
    _$ScheduleDatabase db,
    $SupervisorProfileRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SupervisorProfileRowsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$SupervisorProfileRowsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$SupervisorProfileRowsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> type = const Value.absent(),
                Value<String?> phone = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SupervisorProfileRowsCompanion(
                id: id,
                name: name,
                type: type,
                phone: phone,
                notes: notes,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required String type,
                Value<String?> phone = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SupervisorProfileRowsCompanion.insert(
                id: id,
                name: name,
                type: type,
                phone: phone,
                notes: notes,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $SupervisorProfileRowsTable,
                    SupervisorProfileRow
                  >(table),
                  BaseReferences<
                    _$ScheduleDatabase,
                    $SupervisorProfileRowsTable,
                    SupervisorProfileRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SupervisorProfileRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$ScheduleDatabase,
      $SupervisorProfileRowsTable,
      SupervisorProfileRow,
      $$SupervisorProfileRowsTableFilterComposer,
      $$SupervisorProfileRowsTableOrderingComposer,
      $$SupervisorProfileRowsTableAnnotationComposer,
      $$SupervisorProfileRowsTableCreateCompanionBuilder,
      $$SupervisorProfileRowsTableUpdateCompanionBuilder,
      (
        SupervisorProfileRow,
        BaseReferences<
          _$ScheduleDatabase,
          $SupervisorProfileRowsTable,
          SupervisorProfileRow
        >,
      ),
      SupervisorProfileRow,
      PrefetchHooks Function()
    >;
typedef $$WorkOvertimeRowsTableCreateCompanionBuilder =
    WorkOvertimeRowsCompanion Function({
      required String shiftItemId,
      required String occurrenceDate,
      required int minutes,
      Value<bool> isCompleted,
      Value<String?> completedAt,
      Value<bool> mealAllowanceReceived,
      Value<bool> doubleDay,
      Value<String?> actualWorkingTimes,
      Value<String?> flightAssignment,
      Value<String?> supervisorName,
      Value<String> submissionStatus,
      Value<String?> notes,
      Value<int> rowid,
    });
typedef $$WorkOvertimeRowsTableUpdateCompanionBuilder =
    WorkOvertimeRowsCompanion Function({
      Value<String> shiftItemId,
      Value<String> occurrenceDate,
      Value<int> minutes,
      Value<bool> isCompleted,
      Value<String?> completedAt,
      Value<bool> mealAllowanceReceived,
      Value<bool> doubleDay,
      Value<String?> actualWorkingTimes,
      Value<String?> flightAssignment,
      Value<String?> supervisorName,
      Value<String> submissionStatus,
      Value<String?> notes,
      Value<int> rowid,
    });

final class $$WorkOvertimeRowsTableReferences
    extends
        BaseReferences<
          _$ScheduleDatabase,
          $WorkOvertimeRowsTable,
          WorkOvertimeRow
        > {
  $$WorkOvertimeRowsTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $ScheduleRowsTable _shiftItemIdTable(_$ScheduleDatabase db) => db
      .scheduleRows
      .createAlias('work_overtime_rows__shift_item_id__schedule_rows__id');

  $$ScheduleRowsTableProcessedTableManager get shiftItemId {
    final $_column = $_itemColumn<String>('shift_item_id')!;

    final manager = $$ScheduleRowsTableTableManager(
      $_db,
      $_db.scheduleRows,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_shiftItemIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$WorkOvertimeRowsTableFilterComposer
    extends Composer<_$ScheduleDatabase, $WorkOvertimeRowsTable> {
  $$WorkOvertimeRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get minutes => $composableBuilder(
    column: $table.minutes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isCompleted => $composableBuilder(
    column: $table.isCompleted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get completedAt => $composableBuilder(
    column: $table.completedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get mealAllowanceReceived => $composableBuilder(
    column: $table.mealAllowanceReceived,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get doubleDay => $composableBuilder(
    column: $table.doubleDay,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get actualWorkingTimes => $composableBuilder(
    column: $table.actualWorkingTimes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get flightAssignment => $composableBuilder(
    column: $table.flightAssignment,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get supervisorName => $composableBuilder(
    column: $table.supervisorName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get submissionStatus => $composableBuilder(
    column: $table.submissionStatus,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnFilters(column),
  );

  $$ScheduleRowsTableFilterComposer get shiftItemId {
    final $$ScheduleRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.shiftItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableFilterComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkOvertimeRowsTableOrderingComposer
    extends Composer<_$ScheduleDatabase, $WorkOvertimeRowsTable> {
  $$WorkOvertimeRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get minutes => $composableBuilder(
    column: $table.minutes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isCompleted => $composableBuilder(
    column: $table.isCompleted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get completedAt => $composableBuilder(
    column: $table.completedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get mealAllowanceReceived => $composableBuilder(
    column: $table.mealAllowanceReceived,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get doubleDay => $composableBuilder(
    column: $table.doubleDay,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get actualWorkingTimes => $composableBuilder(
    column: $table.actualWorkingTimes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get flightAssignment => $composableBuilder(
    column: $table.flightAssignment,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get supervisorName => $composableBuilder(
    column: $table.supervisorName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get submissionStatus => $composableBuilder(
    column: $table.submissionStatus,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnOrderings(column),
  );

  $$ScheduleRowsTableOrderingComposer get shiftItemId {
    final $$ScheduleRowsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.shiftItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableOrderingComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkOvertimeRowsTableAnnotationComposer
    extends Composer<_$ScheduleDatabase, $WorkOvertimeRowsTable> {
  $$WorkOvertimeRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => column,
  );

  GeneratedColumn<int> get minutes =>
      $composableBuilder(column: $table.minutes, builder: (column) => column);

  GeneratedColumn<bool> get isCompleted => $composableBuilder(
    column: $table.isCompleted,
    builder: (column) => column,
  );

  GeneratedColumn<String> get completedAt => $composableBuilder(
    column: $table.completedAt,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get mealAllowanceReceived => $composableBuilder(
    column: $table.mealAllowanceReceived,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get doubleDay =>
      $composableBuilder(column: $table.doubleDay, builder: (column) => column);

  GeneratedColumn<String> get actualWorkingTimes => $composableBuilder(
    column: $table.actualWorkingTimes,
    builder: (column) => column,
  );

  GeneratedColumn<String> get flightAssignment => $composableBuilder(
    column: $table.flightAssignment,
    builder: (column) => column,
  );

  GeneratedColumn<String> get supervisorName => $composableBuilder(
    column: $table.supervisorName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get submissionStatus => $composableBuilder(
    column: $table.submissionStatus,
    builder: (column) => column,
  );

  GeneratedColumn<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => column);

  $$ScheduleRowsTableAnnotationComposer get shiftItemId {
    final $$ScheduleRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.shiftItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkOvertimeRowsTableTableManager
    extends
        RootTableManager<
          _$ScheduleDatabase,
          $WorkOvertimeRowsTable,
          WorkOvertimeRow,
          $$WorkOvertimeRowsTableFilterComposer,
          $$WorkOvertimeRowsTableOrderingComposer,
          $$WorkOvertimeRowsTableAnnotationComposer,
          $$WorkOvertimeRowsTableCreateCompanionBuilder,
          $$WorkOvertimeRowsTableUpdateCompanionBuilder,
          (WorkOvertimeRow, $$WorkOvertimeRowsTableReferences),
          WorkOvertimeRow,
          PrefetchHooks Function({bool shiftItemId})
        > {
  $$WorkOvertimeRowsTableTableManager(
    _$ScheduleDatabase db,
    $WorkOvertimeRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WorkOvertimeRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WorkOvertimeRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WorkOvertimeRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> shiftItemId = const Value.absent(),
                Value<String> occurrenceDate = const Value.absent(),
                Value<int> minutes = const Value.absent(),
                Value<bool> isCompleted = const Value.absent(),
                Value<String?> completedAt = const Value.absent(),
                Value<bool> mealAllowanceReceived = const Value.absent(),
                Value<bool> doubleDay = const Value.absent(),
                Value<String?> actualWorkingTimes = const Value.absent(),
                Value<String?> flightAssignment = const Value.absent(),
                Value<String?> supervisorName = const Value.absent(),
                Value<String> submissionStatus = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => WorkOvertimeRowsCompanion(
                shiftItemId: shiftItemId,
                occurrenceDate: occurrenceDate,
                minutes: minutes,
                isCompleted: isCompleted,
                completedAt: completedAt,
                mealAllowanceReceived: mealAllowanceReceived,
                doubleDay: doubleDay,
                actualWorkingTimes: actualWorkingTimes,
                flightAssignment: flightAssignment,
                supervisorName: supervisorName,
                submissionStatus: submissionStatus,
                notes: notes,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String shiftItemId,
                required String occurrenceDate,
                required int minutes,
                Value<bool> isCompleted = const Value.absent(),
                Value<String?> completedAt = const Value.absent(),
                Value<bool> mealAllowanceReceived = const Value.absent(),
                Value<bool> doubleDay = const Value.absent(),
                Value<String?> actualWorkingTimes = const Value.absent(),
                Value<String?> flightAssignment = const Value.absent(),
                Value<String?> supervisorName = const Value.absent(),
                Value<String> submissionStatus = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => WorkOvertimeRowsCompanion.insert(
                shiftItemId: shiftItemId,
                occurrenceDate: occurrenceDate,
                minutes: minutes,
                isCompleted: isCompleted,
                completedAt: completedAt,
                mealAllowanceReceived: mealAllowanceReceived,
                doubleDay: doubleDay,
                actualWorkingTimes: actualWorkingTimes,
                flightAssignment: flightAssignment,
                supervisorName: supervisorName,
                submissionStatus: submissionStatus,
                notes: notes,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$WorkOvertimeRowsTable, WorkOvertimeRow>(table),
                  $$WorkOvertimeRowsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({shiftItemId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (shiftItemId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.shiftItemId,
                        referencedTable: $$WorkOvertimeRowsTableReferences
                            ._shiftItemIdTable(db),
                        referencedColumn: $$WorkOvertimeRowsTableReferences
                            ._shiftItemIdTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$WorkOvertimeRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$ScheduleDatabase,
      $WorkOvertimeRowsTable,
      WorkOvertimeRow,
      $$WorkOvertimeRowsTableFilterComposer,
      $$WorkOvertimeRowsTableOrderingComposer,
      $$WorkOvertimeRowsTableAnnotationComposer,
      $$WorkOvertimeRowsTableCreateCompanionBuilder,
      $$WorkOvertimeRowsTableUpdateCompanionBuilder,
      (WorkOvertimeRow, $$WorkOvertimeRowsTableReferences),
      WorkOvertimeRow,
      PrefetchHooks Function({bool shiftItemId})
    >;
typedef $$WorkFinishTimeCorrectionRowsTableCreateCompanionBuilder =
    WorkFinishTimeCorrectionRowsCompanion Function({
      required String id,
      required String shiftItemId,
      required String occurrenceDate,
      required String previousCompletedAt,
      required String correctedCompletedAt,
      required String correctedAt,
      Value<int> rowid,
    });
typedef $$WorkFinishTimeCorrectionRowsTableUpdateCompanionBuilder =
    WorkFinishTimeCorrectionRowsCompanion Function({
      Value<String> id,
      Value<String> shiftItemId,
      Value<String> occurrenceDate,
      Value<String> previousCompletedAt,
      Value<String> correctedCompletedAt,
      Value<String> correctedAt,
      Value<int> rowid,
    });

final class $$WorkFinishTimeCorrectionRowsTableReferences
    extends
        BaseReferences<
          _$ScheduleDatabase,
          $WorkFinishTimeCorrectionRowsTable,
          WorkFinishTimeCorrectionRow
        > {
  $$WorkFinishTimeCorrectionRowsTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $ScheduleRowsTable _shiftItemIdTable(_$ScheduleDatabase db) =>
      db.scheduleRows.createAlias(
        'work_finish_time_correction_rows__shift_item_id__schedule_rows__id',
      );

  $$ScheduleRowsTableProcessedTableManager get shiftItemId {
    final $_column = $_itemColumn<String>('shift_item_id')!;

    final manager = $$ScheduleRowsTableTableManager(
      $_db,
      $_db.scheduleRows,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_shiftItemIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$WorkFinishTimeCorrectionRowsTableFilterComposer
    extends Composer<_$ScheduleDatabase, $WorkFinishTimeCorrectionRowsTable> {
  $$WorkFinishTimeCorrectionRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get previousCompletedAt => $composableBuilder(
    column: $table.previousCompletedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get correctedCompletedAt => $composableBuilder(
    column: $table.correctedCompletedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get correctedAt => $composableBuilder(
    column: $table.correctedAt,
    builder: (column) => ColumnFilters(column),
  );

  $$ScheduleRowsTableFilterComposer get shiftItemId {
    final $$ScheduleRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.shiftItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableFilterComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkFinishTimeCorrectionRowsTableOrderingComposer
    extends Composer<_$ScheduleDatabase, $WorkFinishTimeCorrectionRowsTable> {
  $$WorkFinishTimeCorrectionRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get previousCompletedAt => $composableBuilder(
    column: $table.previousCompletedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get correctedCompletedAt => $composableBuilder(
    column: $table.correctedCompletedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get correctedAt => $composableBuilder(
    column: $table.correctedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$ScheduleRowsTableOrderingComposer get shiftItemId {
    final $$ScheduleRowsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.shiftItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableOrderingComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkFinishTimeCorrectionRowsTableAnnotationComposer
    extends Composer<_$ScheduleDatabase, $WorkFinishTimeCorrectionRowsTable> {
  $$WorkFinishTimeCorrectionRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => column,
  );

  GeneratedColumn<String> get previousCompletedAt => $composableBuilder(
    column: $table.previousCompletedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get correctedCompletedAt => $composableBuilder(
    column: $table.correctedCompletedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get correctedAt => $composableBuilder(
    column: $table.correctedAt,
    builder: (column) => column,
  );

  $$ScheduleRowsTableAnnotationComposer get shiftItemId {
    final $$ScheduleRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.shiftItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkFinishTimeCorrectionRowsTableTableManager
    extends
        RootTableManager<
          _$ScheduleDatabase,
          $WorkFinishTimeCorrectionRowsTable,
          WorkFinishTimeCorrectionRow,
          $$WorkFinishTimeCorrectionRowsTableFilterComposer,
          $$WorkFinishTimeCorrectionRowsTableOrderingComposer,
          $$WorkFinishTimeCorrectionRowsTableAnnotationComposer,
          $$WorkFinishTimeCorrectionRowsTableCreateCompanionBuilder,
          $$WorkFinishTimeCorrectionRowsTableUpdateCompanionBuilder,
          (
            WorkFinishTimeCorrectionRow,
            $$WorkFinishTimeCorrectionRowsTableReferences,
          ),
          WorkFinishTimeCorrectionRow,
          PrefetchHooks Function({bool shiftItemId})
        > {
  $$WorkFinishTimeCorrectionRowsTableTableManager(
    _$ScheduleDatabase db,
    $WorkFinishTimeCorrectionRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WorkFinishTimeCorrectionRowsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$WorkFinishTimeCorrectionRowsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$WorkFinishTimeCorrectionRowsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> shiftItemId = const Value.absent(),
                Value<String> occurrenceDate = const Value.absent(),
                Value<String> previousCompletedAt = const Value.absent(),
                Value<String> correctedCompletedAt = const Value.absent(),
                Value<String> correctedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => WorkFinishTimeCorrectionRowsCompanion(
                id: id,
                shiftItemId: shiftItemId,
                occurrenceDate: occurrenceDate,
                previousCompletedAt: previousCompletedAt,
                correctedCompletedAt: correctedCompletedAt,
                correctedAt: correctedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String shiftItemId,
                required String occurrenceDate,
                required String previousCompletedAt,
                required String correctedCompletedAt,
                required String correctedAt,
                Value<int> rowid = const Value.absent(),
              }) => WorkFinishTimeCorrectionRowsCompanion.insert(
                id: id,
                shiftItemId: shiftItemId,
                occurrenceDate: occurrenceDate,
                previousCompletedAt: previousCompletedAt,
                correctedCompletedAt: correctedCompletedAt,
                correctedAt: correctedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $WorkFinishTimeCorrectionRowsTable,
                    WorkFinishTimeCorrectionRow
                  >(table),
                  $$WorkFinishTimeCorrectionRowsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({shiftItemId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (shiftItemId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.shiftItemId,
                        referencedTable:
                            $$WorkFinishTimeCorrectionRowsTableReferences
                                ._shiftItemIdTable(db),
                        referencedColumn:
                            $$WorkFinishTimeCorrectionRowsTableReferences
                                ._shiftItemIdTable(db)
                                .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$WorkFinishTimeCorrectionRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$ScheduleDatabase,
      $WorkFinishTimeCorrectionRowsTable,
      WorkFinishTimeCorrectionRow,
      $$WorkFinishTimeCorrectionRowsTableFilterComposer,
      $$WorkFinishTimeCorrectionRowsTableOrderingComposer,
      $$WorkFinishTimeCorrectionRowsTableAnnotationComposer,
      $$WorkFinishTimeCorrectionRowsTableCreateCompanionBuilder,
      $$WorkFinishTimeCorrectionRowsTableUpdateCompanionBuilder,
      (
        WorkFinishTimeCorrectionRow,
        $$WorkFinishTimeCorrectionRowsTableReferences,
      ),
      WorkFinishTimeCorrectionRow,
      PrefetchHooks Function({bool shiftItemId})
    >;
typedef $$WorkOccurrenceCoworkerRowsTableCreateCompanionBuilder =
    WorkOccurrenceCoworkerRowsCompanion Function({
      required String shiftItemId,
      required String occurrenceDate,
      required String rosterCode,
      Value<String?> employerName,
      required String coworkersJson,
      Value<int> rowid,
    });
typedef $$WorkOccurrenceCoworkerRowsTableUpdateCompanionBuilder =
    WorkOccurrenceCoworkerRowsCompanion Function({
      Value<String> shiftItemId,
      Value<String> occurrenceDate,
      Value<String> rosterCode,
      Value<String?> employerName,
      Value<String> coworkersJson,
      Value<int> rowid,
    });

final class $$WorkOccurrenceCoworkerRowsTableReferences
    extends
        BaseReferences<
          _$ScheduleDatabase,
          $WorkOccurrenceCoworkerRowsTable,
          WorkOccurrenceCoworkerRow
        > {
  $$WorkOccurrenceCoworkerRowsTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $ScheduleRowsTable _shiftItemIdTable(_$ScheduleDatabase db) =>
      db.scheduleRows.createAlias(
        'work_occurrence_coworker_rows__shift_item_id__schedule_rows__id',
      );

  $$ScheduleRowsTableProcessedTableManager get shiftItemId {
    final $_column = $_itemColumn<String>('shift_item_id')!;

    final manager = $$ScheduleRowsTableTableManager(
      $_db,
      $_db.scheduleRows,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_shiftItemIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$WorkOccurrenceCoworkerRowsTableFilterComposer
    extends Composer<_$ScheduleDatabase, $WorkOccurrenceCoworkerRowsTable> {
  $$WorkOccurrenceCoworkerRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get rosterCode => $composableBuilder(
    column: $table.rosterCode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get employerName => $composableBuilder(
    column: $table.employerName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get coworkersJson => $composableBuilder(
    column: $table.coworkersJson,
    builder: (column) => ColumnFilters(column),
  );

  $$ScheduleRowsTableFilterComposer get shiftItemId {
    final $$ScheduleRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.shiftItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableFilterComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkOccurrenceCoworkerRowsTableOrderingComposer
    extends Composer<_$ScheduleDatabase, $WorkOccurrenceCoworkerRowsTable> {
  $$WorkOccurrenceCoworkerRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get rosterCode => $composableBuilder(
    column: $table.rosterCode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get employerName => $composableBuilder(
    column: $table.employerName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get coworkersJson => $composableBuilder(
    column: $table.coworkersJson,
    builder: (column) => ColumnOrderings(column),
  );

  $$ScheduleRowsTableOrderingComposer get shiftItemId {
    final $$ScheduleRowsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.shiftItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableOrderingComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkOccurrenceCoworkerRowsTableAnnotationComposer
    extends Composer<_$ScheduleDatabase, $WorkOccurrenceCoworkerRowsTable> {
  $$WorkOccurrenceCoworkerRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => column,
  );

  GeneratedColumn<String> get rosterCode => $composableBuilder(
    column: $table.rosterCode,
    builder: (column) => column,
  );

  GeneratedColumn<String> get employerName => $composableBuilder(
    column: $table.employerName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get coworkersJson => $composableBuilder(
    column: $table.coworkersJson,
    builder: (column) => column,
  );

  $$ScheduleRowsTableAnnotationComposer get shiftItemId {
    final $$ScheduleRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.shiftItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkOccurrenceCoworkerRowsTableTableManager
    extends
        RootTableManager<
          _$ScheduleDatabase,
          $WorkOccurrenceCoworkerRowsTable,
          WorkOccurrenceCoworkerRow,
          $$WorkOccurrenceCoworkerRowsTableFilterComposer,
          $$WorkOccurrenceCoworkerRowsTableOrderingComposer,
          $$WorkOccurrenceCoworkerRowsTableAnnotationComposer,
          $$WorkOccurrenceCoworkerRowsTableCreateCompanionBuilder,
          $$WorkOccurrenceCoworkerRowsTableUpdateCompanionBuilder,
          (
            WorkOccurrenceCoworkerRow,
            $$WorkOccurrenceCoworkerRowsTableReferences,
          ),
          WorkOccurrenceCoworkerRow,
          PrefetchHooks Function({bool shiftItemId})
        > {
  $$WorkOccurrenceCoworkerRowsTableTableManager(
    _$ScheduleDatabase db,
    $WorkOccurrenceCoworkerRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WorkOccurrenceCoworkerRowsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$WorkOccurrenceCoworkerRowsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$WorkOccurrenceCoworkerRowsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> shiftItemId = const Value.absent(),
                Value<String> occurrenceDate = const Value.absent(),
                Value<String> rosterCode = const Value.absent(),
                Value<String?> employerName = const Value.absent(),
                Value<String> coworkersJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => WorkOccurrenceCoworkerRowsCompanion(
                shiftItemId: shiftItemId,
                occurrenceDate: occurrenceDate,
                rosterCode: rosterCode,
                employerName: employerName,
                coworkersJson: coworkersJson,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String shiftItemId,
                required String occurrenceDate,
                required String rosterCode,
                Value<String?> employerName = const Value.absent(),
                required String coworkersJson,
                Value<int> rowid = const Value.absent(),
              }) => WorkOccurrenceCoworkerRowsCompanion.insert(
                shiftItemId: shiftItemId,
                occurrenceDate: occurrenceDate,
                rosterCode: rosterCode,
                employerName: employerName,
                coworkersJson: coworkersJson,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $WorkOccurrenceCoworkerRowsTable,
                    WorkOccurrenceCoworkerRow
                  >(table),
                  $$WorkOccurrenceCoworkerRowsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({shiftItemId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (shiftItemId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.shiftItemId,
                        referencedTable:
                            $$WorkOccurrenceCoworkerRowsTableReferences
                                ._shiftItemIdTable(db),
                        referencedColumn:
                            $$WorkOccurrenceCoworkerRowsTableReferences
                                ._shiftItemIdTable(db)
                                .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$WorkOccurrenceCoworkerRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$ScheduleDatabase,
      $WorkOccurrenceCoworkerRowsTable,
      WorkOccurrenceCoworkerRow,
      $$WorkOccurrenceCoworkerRowsTableFilterComposer,
      $$WorkOccurrenceCoworkerRowsTableOrderingComposer,
      $$WorkOccurrenceCoworkerRowsTableAnnotationComposer,
      $$WorkOccurrenceCoworkerRowsTableCreateCompanionBuilder,
      $$WorkOccurrenceCoworkerRowsTableUpdateCompanionBuilder,
      (WorkOccurrenceCoworkerRow, $$WorkOccurrenceCoworkerRowsTableReferences),
      WorkOccurrenceCoworkerRow,
      PrefetchHooks Function({bool shiftItemId})
    >;
typedef $$WorkSessionRowsTableCreateCompanionBuilder =
    WorkSessionRowsCompanion Function({
      required String id,
      Value<String?> scheduleItemId,
      required String occurrenceDate,
      required String title,
      required int category,
      Value<String?> employerName,
      Value<String?> code,
      Value<String?> timeZoneId,
      Value<String?> supervisorName,
      Value<String> coworkersJson,
      required String intervalsJson,
      Value<String?> completedAt,
      Value<int> rowid,
    });
typedef $$WorkSessionRowsTableUpdateCompanionBuilder =
    WorkSessionRowsCompanion Function({
      Value<String> id,
      Value<String?> scheduleItemId,
      Value<String> occurrenceDate,
      Value<String> title,
      Value<int> category,
      Value<String?> employerName,
      Value<String?> code,
      Value<String?> timeZoneId,
      Value<String?> supervisorName,
      Value<String> coworkersJson,
      Value<String> intervalsJson,
      Value<String?> completedAt,
      Value<int> rowid,
    });

final class $$WorkSessionRowsTableReferences
    extends
        BaseReferences<
          _$ScheduleDatabase,
          $WorkSessionRowsTable,
          WorkSessionRow
        > {
  $$WorkSessionRowsTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $ScheduleRowsTable _scheduleItemIdTable(_$ScheduleDatabase db) => db
      .scheduleRows
      .createAlias('work_session_rows__schedule_item_id__schedule_rows__id');

  $$ScheduleRowsTableProcessedTableManager? get scheduleItemId {
    final $_column = $_itemColumn<String>('schedule_item_id');
    if ($_column == null) return null;
    final manager = $$ScheduleRowsTableTableManager(
      $_db,
      $_db.scheduleRows,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_scheduleItemIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$WorkSessionRowsTableFilterComposer
    extends Composer<_$ScheduleDatabase, $WorkSessionRowsTable> {
  $$WorkSessionRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get category => $composableBuilder(
    column: $table.category,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get employerName => $composableBuilder(
    column: $table.employerName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get code => $composableBuilder(
    column: $table.code,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get timeZoneId => $composableBuilder(
    column: $table.timeZoneId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get supervisorName => $composableBuilder(
    column: $table.supervisorName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get coworkersJson => $composableBuilder(
    column: $table.coworkersJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get intervalsJson => $composableBuilder(
    column: $table.intervalsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get completedAt => $composableBuilder(
    column: $table.completedAt,
    builder: (column) => ColumnFilters(column),
  );

  $$ScheduleRowsTableFilterComposer get scheduleItemId {
    final $$ScheduleRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.scheduleItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableFilterComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkSessionRowsTableOrderingComposer
    extends Composer<_$ScheduleDatabase, $WorkSessionRowsTable> {
  $$WorkSessionRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get category => $composableBuilder(
    column: $table.category,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get employerName => $composableBuilder(
    column: $table.employerName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get code => $composableBuilder(
    column: $table.code,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get timeZoneId => $composableBuilder(
    column: $table.timeZoneId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get supervisorName => $composableBuilder(
    column: $table.supervisorName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get coworkersJson => $composableBuilder(
    column: $table.coworkersJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get intervalsJson => $composableBuilder(
    column: $table.intervalsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get completedAt => $composableBuilder(
    column: $table.completedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$ScheduleRowsTableOrderingComposer get scheduleItemId {
    final $$ScheduleRowsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.scheduleItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableOrderingComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkSessionRowsTableAnnotationComposer
    extends Composer<_$ScheduleDatabase, $WorkSessionRowsTable> {
  $$WorkSessionRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get occurrenceDate => $composableBuilder(
    column: $table.occurrenceDate,
    builder: (column) => column,
  );

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<int> get category =>
      $composableBuilder(column: $table.category, builder: (column) => column);

  GeneratedColumn<String> get employerName => $composableBuilder(
    column: $table.employerName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get code =>
      $composableBuilder(column: $table.code, builder: (column) => column);

  GeneratedColumn<String> get timeZoneId => $composableBuilder(
    column: $table.timeZoneId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get supervisorName => $composableBuilder(
    column: $table.supervisorName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get coworkersJson => $composableBuilder(
    column: $table.coworkersJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get intervalsJson => $composableBuilder(
    column: $table.intervalsJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get completedAt => $composableBuilder(
    column: $table.completedAt,
    builder: (column) => column,
  );

  $$ScheduleRowsTableAnnotationComposer get scheduleItemId {
    final $$ScheduleRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.scheduleItemId,
      referencedTable: $db.scheduleRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ScheduleRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.scheduleRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WorkSessionRowsTableTableManager
    extends
        RootTableManager<
          _$ScheduleDatabase,
          $WorkSessionRowsTable,
          WorkSessionRow,
          $$WorkSessionRowsTableFilterComposer,
          $$WorkSessionRowsTableOrderingComposer,
          $$WorkSessionRowsTableAnnotationComposer,
          $$WorkSessionRowsTableCreateCompanionBuilder,
          $$WorkSessionRowsTableUpdateCompanionBuilder,
          (WorkSessionRow, $$WorkSessionRowsTableReferences),
          WorkSessionRow,
          PrefetchHooks Function({bool scheduleItemId})
        > {
  $$WorkSessionRowsTableTableManager(
    _$ScheduleDatabase db,
    $WorkSessionRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WorkSessionRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WorkSessionRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WorkSessionRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String?> scheduleItemId = const Value.absent(),
                Value<String> occurrenceDate = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<int> category = const Value.absent(),
                Value<String?> employerName = const Value.absent(),
                Value<String?> code = const Value.absent(),
                Value<String?> timeZoneId = const Value.absent(),
                Value<String?> supervisorName = const Value.absent(),
                Value<String> coworkersJson = const Value.absent(),
                Value<String> intervalsJson = const Value.absent(),
                Value<String?> completedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => WorkSessionRowsCompanion(
                id: id,
                scheduleItemId: scheduleItemId,
                occurrenceDate: occurrenceDate,
                title: title,
                category: category,
                employerName: employerName,
                code: code,
                timeZoneId: timeZoneId,
                supervisorName: supervisorName,
                coworkersJson: coworkersJson,
                intervalsJson: intervalsJson,
                completedAt: completedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                Value<String?> scheduleItemId = const Value.absent(),
                required String occurrenceDate,
                required String title,
                required int category,
                Value<String?> employerName = const Value.absent(),
                Value<String?> code = const Value.absent(),
                Value<String?> timeZoneId = const Value.absent(),
                Value<String?> supervisorName = const Value.absent(),
                Value<String> coworkersJson = const Value.absent(),
                required String intervalsJson,
                Value<String?> completedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => WorkSessionRowsCompanion.insert(
                id: id,
                scheduleItemId: scheduleItemId,
                occurrenceDate: occurrenceDate,
                title: title,
                category: category,
                employerName: employerName,
                code: code,
                timeZoneId: timeZoneId,
                supervisorName: supervisorName,
                coworkersJson: coworkersJson,
                intervalsJson: intervalsJson,
                completedAt: completedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$WorkSessionRowsTable, WorkSessionRow>(table),
                  $$WorkSessionRowsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({scheduleItemId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (scheduleItemId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.scheduleItemId,
                        referencedTable: $$WorkSessionRowsTableReferences
                            ._scheduleItemIdTable(db),
                        referencedColumn: $$WorkSessionRowsTableReferences
                            ._scheduleItemIdTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$WorkSessionRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$ScheduleDatabase,
      $WorkSessionRowsTable,
      WorkSessionRow,
      $$WorkSessionRowsTableFilterComposer,
      $$WorkSessionRowsTableOrderingComposer,
      $$WorkSessionRowsTableAnnotationComposer,
      $$WorkSessionRowsTableCreateCompanionBuilder,
      $$WorkSessionRowsTableUpdateCompanionBuilder,
      (WorkSessionRow, $$WorkSessionRowsTableReferences),
      WorkSessionRow,
      PrefetchHooks Function({bool scheduleItemId})
    >;

class $ScheduleDatabaseManager {
  final _$ScheduleDatabase _db;
  $ScheduleDatabaseManager(this._db);
  $$AcademicTermRowsTableTableManager get academicTermRows =>
      $$AcademicTermRowsTableTableManager(_db, _db.academicTermRows);
  $$ScheduleRowsTableTableManager get scheduleRows =>
      $$ScheduleRowsTableTableManager(_db, _db.scheduleRows);
  $$IntervalRowsTableTableManager get intervalRows =>
      $$IntervalRowsTableTableManager(_db, _db.intervalRows);
  $$PreferenceRowsTableTableManager get preferenceRows =>
      $$PreferenceRowsTableTableManager(_db, _db.preferenceRows);
  $$WorkCodeLegendRowsTableTableManager get workCodeLegendRows =>
      $$WorkCodeLegendRowsTableTableManager(_db, _db.workCodeLegendRows);
  $$ScheduleImportHistoryRowsTableTableManager get scheduleImportHistoryRows =>
      $$ScheduleImportHistoryRowsTableTableManager(
        _db,
        _db.scheduleImportHistoryRows,
      );
  $$SupervisorProfileRowsTableTableManager get supervisorProfileRows =>
      $$SupervisorProfileRowsTableTableManager(_db, _db.supervisorProfileRows);
  $$WorkOvertimeRowsTableTableManager get workOvertimeRows =>
      $$WorkOvertimeRowsTableTableManager(_db, _db.workOvertimeRows);
  $$WorkFinishTimeCorrectionRowsTableTableManager
  get workFinishTimeCorrectionRows =>
      $$WorkFinishTimeCorrectionRowsTableTableManager(
        _db,
        _db.workFinishTimeCorrectionRows,
      );
  $$WorkOccurrenceCoworkerRowsTableTableManager
  get workOccurrenceCoworkerRows =>
      $$WorkOccurrenceCoworkerRowsTableTableManager(
        _db,
        _db.workOccurrenceCoworkerRows,
      );
  $$WorkSessionRowsTableTableManager get workSessionRows =>
      $$WorkSessionRowsTableTableManager(_db, _db.workSessionRows);
}
