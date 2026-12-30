import 'dart:convert';
import 'dart:math';

import 'schedule.dart';
import 'tracked_roster.dart';

String newEvidenceId() {
  final rng = Random.secure();
  return base64Url.encode(List.generate(18, (_) => rng.nextInt(256)));
}

String occurrenceLink(String itemId, CivilDate date) => 'occ:$date:$itemId';
String sessionLink(String sessionId) => 'session:$sessionId';

enum HourCategory {
  regular('Regular'),
  additional('Additional ordinary'),
  overtime('Overtime'),
  callOut('Call-out'),
  doubleDay('Double time'),
  allowance('Allowance'),
  other('Other'),
  unknown('Unknown');

  const HourCategory(this.label);
  final String label;
}

enum HourUnit {
  worked('Worked duration'),
  base('Payable base hours'),
  credited('Credited hours'),
  equivalent('Rate-weighted equivalent'),
  unspecified('Unspecified');

  const HourUnit(this.label);
  final String label;
}

enum LineRole {
  detail('Individual line'),
  subtotal('Subtotal'),
  total('Grand total');

  const LineRole(this.label);
  final String label;
}

enum EvidenceStatus {
  draft('Draft'),
  recorded('Recorded'),
  submitted('Submitted');

  const EvidenceStatus(this.label);
  final String label;
}

enum EvidenceSource {
  personal('Personal note'),
  instruction('Supervisor instruction'),
  report('Submitted report'),
  other('Other'),
  statement('Statement');

  const EvidenceSource(this.label);
  final String label;
}

enum ReviewStatus {
  reviewed('Reviewed'),
  clarify('Needs clarification'),
  explained('Explained');

  const ReviewStatus(this.label);
  final String label;
}

Never _invalid() => throw const FormatException(
  'Check the record fields, dates and quantities.',
);
CivilDate _date(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) _invalid();
  final parts = value.split('-').map(int.parse).toList();
  final date = CivilDate(parts[0], parts[1], parts[2]);
  if (!date.isValid) _invalid();
  return date;
}

class HourQuantity {
  const HourQuantity._(this.original, this.isDecimal, this.ticks);
  final String original;
  final bool isDecimal;
  // Millionths of a minute represent both whole minutes and six decimal hours exactly.
  final int ticks;
  static const perMinute = 1000000;
  factory HourQuantity.decimal(String input) {
    final value = input.trim();
    if (!RegExp(r'^\d{1,7}(\.\d{1,6})?$').hasMatch(value)) {
      throw const FormatException('Enter hours with up to 6 decimal places.');
    }
    final parts = value.split('.');
    return HourQuantity._(
      value,
      true,
      60 *
          (int.parse(parts.first) * perMinute +
              (parts.length == 1 ? 0 : int.parse(parts.last.padRight(6, '0')))),
    );
  }
  factory HourQuantity.hm(String hours, String minutes) {
    final h = hours.trim(), m = minutes.trim();
    if (h.isEmpty && m.isEmpty ||
        !RegExp(r'^\d{0,7}$').hasMatch(h) ||
        !RegExp(r'^\d{0,2}$').hasMatch(m) ||
        (int.tryParse(m) ?? 0) > 59) {
      throw const FormatException(
        'Enter whole hours and minutes from 0 to 59.',
      );
    }
    final hh = h.isEmpty ? '0' : h, mm = m.padLeft(2, '0');
    return HourQuantity._(
      '$hh:$mm',
      false,
      (int.parse(hh) * 60 + int.parse(mm)) * perMinute,
    );
  }
  factory HourQuantity.fromMinutes(int minutes) =>
      HourQuantity.hm((minutes ~/ 60).toString(), (minutes % 60).toString());
  String get display => formatTicks(ticks);
  static String formatTicks(int ticks, {bool signed = false}) {
    final sign = ticks < 0
        ? '-'
        : signed && ticks > 0
        ? '+'
        : '';
    final minutes = ticks.abs() ~/ perMinute;
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    final fraction = ticks.abs() % perMinute;
    final suffix = fraction == 0
        ? ''
        : '.${fraction.toString().padLeft(6, '0').replaceFirst(RegExp(r'0+$'), '')}';
    return sign +
        [
          if (hours != 0 || rest == 0 && fraction == 0) '${hours}h',
          if (rest != 0 || fraction != 0) '$rest${suffix}m',
        ].join(' ');
  }

  Map<String, dynamic> toJson() => {'original': original, 'decimal': isDecimal};
  factory HourQuantity.fromJson(Map<String, dynamic> json) {
    final value = json['original'] as String;
    if (json['decimal'] as bool) return HourQuantity.decimal(value);
    final parts = value.split(':');
    if (parts.length != 2) _invalid();
    return HourQuantity.hm(parts.first, parts.last);
  }
}

class HourReview {
  const HourReview({
    required this.status,
    required this.snapshot,
    this.note = '',
    this.date,
  });
  final ReviewStatus status;
  final String snapshot, note;
  final CivilDate? date;
  Map<String, dynamic> toJson() => {
    'status': status.name,
    'snapshot': snapshot,
    'note': note,
    'date': date?.toString(),
  };
  factory HourReview.fromJson(Map<String, dynamic> j) => HourReview(
    status: ReviewStatus.values.byName(j['status']),
    snapshot: j['snapshot'],
    note: j['note'],
    date: j['date'] == null ? null : _date(j['date']),
  );
}

class HourLine {
  const HourLine({
    required this.id,
    required this.category,
    required this.unit,
    this.quantity,
    this.date,
    this.link,
    this.role = LineRole.detail,
    this.label = '',
    this.rate = '',
    this.note = '',
    this.review,
  });
  final String id, label, rate, note;
  final HourCategory category;
  final HourUnit unit;
  final HourQuantity? quantity;
  final CivilDate? date;
  final String? link;
  final LineRole role;
  final HourReview? review;
  HourLine withReview(HourReview value) => HourLine(
    id: id,
    category: category,
    unit: unit,
    quantity: quantity,
    date: date,
    link: link,
    role: role,
    label: label,
    rate: rate,
    note: note,
    review: value,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'category': category.name,
    'unit': unit.name,
    'quantity': quantity?.toJson(),
    'date': date?.toString(),
    'link': link,
    'role': role.name,
    'label': label,
    'rate': rate,
    'note': note,
    'review': review?.toJson(),
  };
  factory HourLine.fromJson(Map<String, dynamic> j) => HourLine(
    id: j['id'],
    category: HourCategory.values.byName(j['category']),
    unit: HourUnit.values.byName(j['unit']),
    quantity: j['quantity'] == null
        ? null
        : HourQuantity.fromJson(j['quantity']),
    date: j['date'] == null ? null : _date(j['date']),
    link: j['link'],
    role: LineRole.values.byName(j['role']),
    label: j['label'],
    rate: j['rate'],
    note: j['note'],
    review: j['review'] == null ? null : HourReview.fromJson(j['review']),
  );
}

class HourDocument {
  HourDocument({
    required this.id,
    required this.revision,
    required this.employer,
    required this.start,
    required this.end,
    required this.source,
    required this.status,
    required List<HourLine> lines,
    this.provider = '',
    this.reference = '',
    this.note = '',
    this.issued,
    this.partial = false,
  }) : lines = List.unmodifiable(lines);
  final String id, employer, provider, reference, note;
  final int revision;
  final CivilDate start, end;
  final CivilDate? issued;
  final EvidenceSource source;
  final EvidenceStatus status;
  final List<HourLine> lines;
  final bool partial;
  bool get isStatement => source == EvidenceSource.statement;
  bool covers(CivilDate day) =>
      start.compareTo(day) <= 0 && end.compareTo(day) >= 0;
  void validate() {
    if (id.trim().isEmpty ||
        id.length > 128 ||
        revision < 1 ||
        employer.trim().isEmpty ||
        [employer, provider, reference, note].any((s) => s.length > 2000) ||
        start.compareTo(end) > 0 ||
        end.compareTo(start.addDays(3660)) > 0 ||
        lines.isEmpty ||
        lines.length > 1000 ||
        lines.map((l) => l.id).toSet().length != lines.length ||
        (isStatement
            ? provider.trim().isEmpty || status == EvidenceStatus.submitted
            : lines.length != 1 || lines.single.quantity == null || partial)) {
      _invalid();
    }
    for (final d in [start, end, ?issued]) {
      _date(d.toString());
    }
    for (final l in lines) {
      if (l.id.trim().isEmpty ||
          l.id.length > 128 ||
          [l.label, l.note, l.link ?? ''].any((s) => s.length > 2000) ||
          (l.link != null && l.link!.trim().isEmpty) ||
          (l.date != null && !covers(_date(l.date.toString()))) ||
          l.rate.isNotEmpty &&
              !RegExp(r'^\d{1,12}(\.\d{1,10})?$').hasMatch(l.rate)) {
        _invalid();
      }
      final r = l.review;
      if (r != null) {
        if (r.snapshot.isEmpty ||
            r.snapshot.length > 1000000 ||
            r.note.length > 2000) {
          _invalid();
        }
        if (r.date != null) _date(r.date.toString());
      }
    }
  }

  String get duplicateKey => jsonEncode([
    employer.trim(),
    start.toString(),
    end.toString(),
    provider.trim().toLowerCase(),
    reference.trim(),
    source.name,
    lines
        .map(
          (l) => jsonEncode([
            l.category.name,
            l.unit.name,
            l.role.name,
            l.date?.toString(),
            l.link,
            l.label.trim(),
            l.quantity?.ticks,
            l.rate,
          ]),
        )
        .toList()
      ..sort(),
  ]);
  HourDocument reviewLine(String lineId, HourReview review) => HourDocument(
    id: id,
    revision: revision + 1,
    employer: employer,
    start: start,
    end: end,
    source: source,
    status: status,
    lines: [
      for (final line in lines)
        line.id == lineId ? line.withReview(review) : line,
    ],
    provider: provider,
    reference: reference,
    note: note,
    issued: issued,
    partial: partial,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'revision': revision,
    'employer': employer,
    'start': start.toString(),
    'end': end.toString(),
    'source': source.name,
    'status': status.name,
    'lines': lines.map((l) => l.toJson()).toList(),
    'provider': provider,
    'reference': reference,
    'note': note,
    'issued': issued?.toString(),
    'partial': partial,
  };
  factory HourDocument.fromJson(Map<String, dynamic> j) {
    try {
      return HourDocument(
        id: j['id'],
        revision: j['revision'],
        employer: j['employer'],
        start: _date(j['start']),
        end: _date(j['end']),
        source: EvidenceSource.values.byName(j['source']),
        status: EvidenceStatus.values.byName(j['status']),
        lines: [for (final l in j['lines'] as List) HourLine.fromJson(l)],
        provider: j['provider'],
        reference: j['reference'],
        note: j['note'],
        issued: j['issued'] == null ? null : _date(j['issued']),
        partial: j['partial'],
      )..validate();
    } catch (_) {
      _invalid();
    }
  }
}

class HourFact {
  final TrackedRoster? tracking;
  final String? zone;
  final List<(int, int)> spans;
  final bool doubleDay, hasPause;
  final int extraMinutes;
  final String? payScope;
  const HourFact({
    this.tracking,
    this.zone,
    this.spans = const [],
    this.doubleDay = false,
    this.hasPause = false,
    this.extraMinutes = 0,
    this.payScope,
    required this.link,
    required this.date,
    required this.employer,
    required this.title,
    required this.status,
    required this.pending,
    this.estimated = false,
    required this.scheduledMinutes,
    required this.values,
    this.unavailable = const {},
    required this.explanation,
    required this.fingerprint,
  });
  final String link, employer, title, status, fingerprint;
  final CivilDate date;
  final bool pending, estimated;
  final int scheduledMinutes;
  final Map<(HourCategory, HourUnit), int> values;

  /// Relevant but unresolved dimensions cannot be omitted from a complete total.
  final Set<(HourCategory, HourUnit)> unavailable;
  final List<String> explanation;
}
