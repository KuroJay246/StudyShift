import 'package:flutter/material.dart';

import '../../domain/hour_evidence.dart';
import '../../domain/schedule.dart';
import '../design/studyshift_spacing.dart' as design;

typedef _Space = design.StudyShiftSpacing;

class HourEntryPage extends StatefulWidget {
  const HourEntryPage({
    super.key,
    required this.statement,
    required this.employer,
    required this.start,
    required this.end,
    required this.facts,
    required this.onSave,
    this.factsForPeriod,
    this.existing,
    this.initialLink,
  });

  final bool statement;
  final String employer;
  final CivilDate start, end;
  final List<HourFact> facts;
  final List<HourFact> Function(CivilDate start, CivilDate end)? factsForPeriod;
  final Future<void> Function(HourDocument) onSave;
  final HourDocument? existing;
  final String? initialLink;

  @override
  State<HourEntryPage> createState() => _HourEntryState();
}

// Keep raw input separate from immutable evidence while editing. The domain
// parser alone decides precision, validity and the conversion preview.
class _Line {
  _Line([HourLine? original])
    : id = original?.id ?? newEvidenceId(),
      label = original?.label ?? '',
      rate = original?.rate ?? '',
      note = original?.note ?? '',
      category = original?.category ?? HourCategory.unknown,
      unit = original?.unit ?? HourUnit.unspecified,
      role = original?.role ?? LineRole.detail,
      link = original?.link,
      date = original?.date,
      review = original?.review {
    final value = original?.quantity;
    if (value == null) return;
    decimal = value.isDecimal;
    if (decimal) {
      amount = value.original;
    } else {
      final parts = value.original.split(':');
      hours = parts.first;
      minutes = parts.last;
    }
  }
  final String id;
  final HourReview? review;
  String label, rate, note;
  String? link;
  CivilDate? date;
  HourCategory category;
  HourUnit unit;
  LineRole role;
  bool decimal = false;
  String hours = '', minutes = '', amount = '';

  HourQuantity? get quantity {
    if (decimal) {
      return amount.trim().isEmpty ? null : HourQuantity.decimal(amount);
    }
    return hours.trim().isEmpty && minutes.trim().isEmpty
        ? null
        : HourQuantity.hm(hours, minutes);
  }

  HourLine build() => HourLine(
    id: id,
    category: category,
    unit: unit,
    role: role,
    quantity: quantity,
    link: link,
    date: date,
    label: label,
    rate: rate.trim(),
    note: note,
    review: review,
  );
}

class _HourEntryState extends State<HourEntryPage> {
  bool _busy = false, _dirty = false;
  String? _error;
  HourDocument? get _existing => widget.existing;
  bool get _statement => _existing?.isStatement ?? widget.statement;
  late final _id = _existing?.id ?? newEvidenceId();
  late String _employer = _existing?.employer ?? widget.employer;
  late String _provider =
      _existing?.provider ?? (_statement ? 'TimeForce' : '');
  late String _reference = _existing?.reference ?? '';
  late String _note = _existing?.note ?? '';
  late CivilDate _start = _existing?.start ?? widget.start;
  late CivilDate _end = _existing?.end ?? widget.end;
  late CivilDate? _issued = _existing?.issued;
  late bool _partial = _existing?.partial ?? false;
  late bool _submitted = _existing?.status == EvidenceStatus.submitted;
  late EvidenceSource _source =
      _existing?.source ??
      (_statement ? EvidenceSource.statement : EvidenceSource.personal);
  late final List<_Line> _lines;

  @override
  void initState() {
    super.initState();
    _lines = _existing?.lines.map(_Line.new).toList() ?? [_Line()];
    if (_existing == null && widget.initialLink != null) {
      final line = _lines.single;
      line.link = widget.initialLink;
      line.date = _match(line)?.date;
    }
  }

  (CivilDate, CivilDate)? _cachedPeriod;
  List<HourFact> _periodFacts = const [];
  List<HourFact> get _available {
    if (_start == widget.start && _end == widget.end ||
        widget.factsForPeriod == null) {
      return widget.facts;
    }
    if (_start.compareTo(_end) > 0 ||
        _end.compareTo(_start.addDays(3660)) > 0) {
      return const [];
    }
    if (_cachedPeriod != (_start, _end)) {
      _periodFacts = widget.factsForPeriod!(_start, _end);
      _cachedPeriod = (_start, _end);
    }
    return _periodFacts;
  }

  Iterable<HourFact> _eligible(_Line line) => _available.where(
    (fact) =>
        _employer.trim().isNotEmpty &&
        fact.employer.trim() == _employer.trim() &&
        fact.date.compareTo(_start) >= 0 &&
        fact.date.compareTo(_end) <= 0 &&
        (line.date == null || line.date == fact.date),
  );

  HourFact? _match(_Line line) {
    if (line.link == null) return null;
    return _eligible(line).where((fact) => fact.link == line.link).singleOrNull;
  }

  void _change(VoidCallback edit) => setState(() {
    edit();
    _dirty = true;
    _error = null;
  });

  String _date(CivilDate date) =>
      '${MaterialLocalizations.of(context).formatMediumDate(date.toDateTime())} ${date.year}';

  Future<bool> _confirm(
    String title,
    Widget content,
    String action, {
    bool leaving = false,
  }) async {
    FocusManager.instance.primaryFocus?.unfocus();
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.all(_Space.pageMargin),
            title: Text(title),
            content: content,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(leaving ? 'Keep editing' : 'Cancel'),
              ),
              FilledButton(
                key: const ValueKey('confirm-hours'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _leave(bool popped, bool? result) async {
    if (popped || _busy || !_dirty) return;
    if (await _confirm(
          'Discard changes?',
          const Text('These edits have not been saved.'),
          'Discard',
          leaving: true,
        ) &&
        mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _save({bool draft = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_employer.trim().isEmpty) {
        throw const FormatException('Enter the employer.');
      }
      if (_statement && _provider.trim().isEmpty) {
        throw const FormatException('Enter the statement provider.');
      }
      if (_start.compareTo(_end) > 0) {
        throw const FormatException(
          'Choose an end date on or after the start.',
        );
      }
      if (_end.compareTo(_start.addDays(3660)) > 0) {
        throw const FormatException('Choose a period of ten years or less.');
      }
      final lines = <HourLine>[];
      for (final line in _lines) {
        final prefix = _statement ? 'Line ${lines.length + 1} · ' : '';
        if (line.link != null && _match(line) == null) {
          throw FormatException(
            '${prefix}Choose a matching shift or leave unallocated.',
          );
        }
        if (line.date case final date?) {
          if (date.compareTo(_start) < 0 || date.compareTo(_end) > 0) {
            throw FormatException('${prefix}Choose a date within this period.');
          }
        }
        try {
          lines.add(line.build());
        } on FormatException catch (error) {
          throw FormatException('$prefix${error.message}');
        }
        if (!_statement && lines.last.quantity == null) {
          throw const FormatException(
            'Enter hours or minutes. Enter 0 for zero hours.',
          );
        }
      }
      final doc = HourDocument(
        id: _id,
        revision: (_existing?.revision ?? 0) + 1,
        employer: _employer.trim(),
        start: _start,
        end: _end,
        source: _source,
        status: draft
            ? EvidenceStatus.draft
            : _submitted
            ? EvidenceStatus.submitted
            : EvidenceStatus.recorded,
        lines: lines,
        provider: _provider.trim(),
        reference: _reference,
        note: _note,
        issued: _issued,
        partial: _partial,
      )..validate();
      final confirmed = await _confirm(
        draft
            ? 'Save draft?'
            : _existing == null
            ? 'Save record?'
            : 'Save changes?',
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(doc.employer),
            Text(
              _start == _end
                  ? _date(_start)
                  : '${_date(_start)} – ${_date(_end)}',
            ),
            Text(
              '${_statement ? doc.provider : doc.source.label} · ${doc.status.label}${_partial ? ' · Partial' : ''}',
            ),
            for (final (i, line) in doc.lines.indexed) ...[
              const Divider(),
              Text(
                [
                  if (_statement) '${i + 1}. ${line.role.label}',
                  if (line.label.isNotEmpty) line.label,
                  line.category.label,
                ].join(' · '),
              ),
              Text(
                '${line.quantity?.display ?? 'Not supplied'} · ${line.unit.label}',
              ),
              Text(
                [
                  if (line.date case final day?) _date(day),
                  _match(_lines[i])?.title ?? 'Unallocated',
                ].join(' · '),
              ),
              if (line.rate.isNotEmpty) Text('Rate as supplied · ${line.rate}'),
            ],
            const SizedBox(height: _Space.x3),
            const Text(
              'For comparison only. Your tracked hours and pay rules stay the same.',
            ),
          ],
        ),
        draft ? 'Save draft' : 'Save',
      );
      if (!confirmed || !mounted) return;
      await widget.onSave(doc);
      if (mounted) Navigator.of(context).pop(true);
    } on FormatException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Could not save this record. Check your entries and try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(
    String id,
    String label,
    String value,
    ValueChanged<String> update, {
    TextInputType? keyboard,
    bool multiline = false,
  }) => TextFormField(
    key: ValueKey(id),
    initialValue: value,
    maxLines: multiline ? null : 1,
    keyboardType: keyboard,
    // Keep the live conversion below the input above the Android keyboard.
    scrollPadding: EdgeInsets.fromLTRB(
      20,
      20,
      20,
      keyboard == null ? 20 : MediaQuery.textScalerOf(context).scale(76),
    ),
    textInputAction: multiline ? TextInputAction.newline : TextInputAction.next,
    decoration: InputDecoration(labelText: label),
    onChanged: (value) => _change(() => update(value)),
  );

  Widget _row(
    String title,
    String value,
    VoidCallback action, {
    String? id,
    VoidCallback? clear,
  }) => ListTile(
    key: id == null ? null : ValueKey(id),
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(
      value,
      style: TextStyle(color: Theme.of(context).colorScheme.primary),
    ),
    trailing: clear == null
        ? const Icon(Icons.expand_more)
        : IconButton(
            tooltip: 'Clear $title',
            icon: const Icon(Icons.close),
            onPressed: () => _change(clear),
          ),
    onTap: action,
  );

  Future<void> _pickDate(
    CivilDate initial,
    ValueChanged<CivilDate> update, {
    bool within = false,
  }) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final limited = within && _start.compareTo(_end) <= 0;
    final first = limited ? _start.toDateTime() : DateTime(1900);
    final last = limited ? _end.toDateTime() : DateTime(9999, 12, 31);
    final current = initial.toDateTime();
    final date = await showDatePicker(
      context: context,
      initialDate: current.isBefore(first)
          ? first
          : current.isAfter(last)
          ? last
          : current,
      firstDate: first,
      lastDate: last,
    );
    if (date != null && mounted) {
      _change(() => update(CivilDate.fromDateTime(date)));
    }
  }

  Future<void> _pick<T>(
    String title,
    List<T> options,
    T current,
    String Function(T) label,
    ValueChanged<T> update, {
    String? Function(T)? detail,
  }) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final index = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: options.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.all(_Space.pageMargin),
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              );
            }
            final option = options[index - 1];
            final subtitle = detail?.call(option);
            return ListTile(
              title: Text(label(option)),
              subtitle: subtitle == null ? null : Text(subtitle),
              selected: option == current,
              trailing: option == current ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(ctx, index - 1),
            );
          },
        ),
      ),
    );
    if (index != null && mounted) _change(() => update(options[index]));
  }

  Widget _choice<T>(
    String title,
    List<T> options,
    T value,
    String Function(T) label,
    ValueChanged<T> update, {
    String? id,
  }) => _row(
    title,
    label(value),
    () => _pick(title, options, value, label, update),
    id: id,
  );

  Widget _link(_Line line, int i) {
    final match = _match(line);
    return _row(
      'Linked shift',
      line.link == null
          ? 'Unallocated'
          : match == null
          ? 'Check this link'
          : '${match.title} · ${_date(match.date)}',
      () {
        final options = _eligible(line).toList();
        _pick<HourFact?>(
          options.isEmpty
              ? 'No matching shifts for this employer and date'
              : 'Choose a shift',
          [null, ...options],
          match,
          (fact) => fact?.title ?? 'Leave unallocated',
          (fact) {
            line.link = fact?.link;
            // A manual line inherits its date from the selected shift.
            // Statement dates can be transcribed independently of a link.
            if (fact != null || !_statement) line.date = fact?.date;
          },
          detail: (fact) => fact == null
              ? null
              : '${_date(fact.date)} · ${fact.status} · ${HourQuantity.fromMinutes(fact.scheduledMinutes).display} scheduled\n${fact.explanation.take(2).join(' · ')}',
        );
      },
      id: 'link-$i',
    );
  }

  Widget _details() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        _statement
            ? 'Copy figures from your statement. StudyShift does not connect to your provider.'
            : 'Record hours for comparison. This won’t change tracked work or submit a report.',
      ),
      const SizedBox(height: _Space.x4),
      _field('employer', 'Employer', _employer, (v) => _employer = v),
      _row(
        'Start date',
        _date(_start),
        () => _pickDate(_start, (date) {
          if (_end == _start) _end = date;
          _start = date;
        }),
      ),
      _row(
        'End date',
        _date(_end),
        () => _pickDate(_end, (date) => _end = date),
      ),
      if (_statement) ...[
        _field('provider', 'Provider', _provider, (v) => _provider = v),
        const SizedBox(height: _Space.x3),
        _field(
          'reference',
          'Reference (optional)',
          _reference,
          (v) => _reference = v,
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Partial statement'),
          value: _partial,
          onChanged: (v) => _change(() => _partial = v!),
        ),
      ] else ...[
        _choice(
          'Source',
          EvidenceSource.values
              .where((s) => s != EvidenceSource.statement)
              .toList(),
          _source,
          (v) => v.label,
          (v) => _source = v,
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Already submitted'),
          value: _submitted,
          onChanged: (v) => _change(() => _submitted = v!),
        ),
      ],
      if (_statement ||
          _source == EvidenceSource.instruction ||
          _issued != null)
        _row(
          _statement ? 'Issue date' : 'Instruction date',
          _issued == null ? 'Optional' : _date(_issued!),
          () => _pickDate(_issued ?? _start, (date) => _issued = date),
          clear: _issued == null ? null : () => _issued = null,
        ),
      _field(
        'note',
        'Note (optional)',
        _note,
        (v) => _note = v,
        multiline: true,
      ),
    ],
  );

  Widget _quantity(_Line line, int i) {
    String? preview;
    bool invalid = false;
    try {
      final value = line.quantity;
      if (value != null) {
        preview = line.decimal
            ? '${value.original} hours = ${value.display}'
            : value.display;
      }
    } on FormatException catch (error) {
      invalid = true;
      preview = error.message;
    }
    const decimal = TextInputType.numberWithOptions(decimal: true);
    final hours = _field(
      'hours-$i',
      'Hours',
      line.hours,
      (v) => line.hours = v,
      keyboard: TextInputType.number,
    );
    final mins = _field(
      'minutes-$i',
      'Minutes',
      line.minutes,
      (v) => line.minutes = v,
      keyboard: TextInputType.number,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _choice(
          'Format',
          [false, true],
          line.decimal,
          (v) => v ? 'Decimal hours' : 'Hours and minutes',
          (v) => line.decimal = v,
          id: 'format-$i',
        ),
        if (line.decimal)
          _field(
            'decimal-$i',
            'Decimal hours',
            line.amount,
            (v) => line.amount = v,
            keyboard: decimal,
          )
        else
          LayoutBuilder(
            builder: (context, bounds) =>
                bounds.maxWidth < MediaQuery.textScalerOf(context).scale(250)
                ? Column(
                    children: [
                      hours,
                      const SizedBox(height: _Space.x3),
                      mins,
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: hours),
                      const SizedBox(width: _Space.x3),
                      Expanded(child: mins),
                    ],
                  ),
          ),
        const SizedBox(height: _Space.x2),
        Semantics(
          liveRegion: true,
          child: Text(
            preview ??
                (_statement
                    ? 'Leave blank if no hours are shown. Enter 0 for zero.'
                    : 'Enter the time to compare.'),
            style: TextStyle(
              color: invalid
                  ? Theme.of(context).colorScheme.error
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Widget _line(_Line line, int i) {
    final fields = <Widget>[
      if (_statement) ...[
        _choice(
          'Line type',
          LineRole.values,
          line.role,
          (v) => v.label,
          (v) => line.role = v,
        ),
        _field('label-$i', 'Line label', line.label, (v) => line.label = v),
      ],
      _choice(
        'Category',
        HourCategory.values,
        line.category,
        (v) => v.label,
        (v) => line.category = v,
      ),
      _choice(
        'Unit',
        HourUnit.values,
        line.unit,
        (v) => v.label,
        (v) => line.unit = v,
      ),
      _quantity(line, i),
      if (_statement) ...[
        const SizedBox(height: _Space.x3),
        _field(
          'rate-$i',
          'Rate (optional)',
          line.rate,
          (v) => line.rate = v,
          keyboard: const TextInputType.numberWithOptions(decimal: true),
        ),
        _row(
          'Line date',
          line.date == null ? 'Whole period' : _date(line.date!),
          () => _pickDate(
            line.date ?? _start,
            (date) => line.date = date,
            within: true,
          ),
          clear: line.date == null ? null : () => line.date = null,
        ),
        _field(
          'line-note-$i',
          'Line note',
          line.note,
          (v) => line.note = v,
          multiline: true,
        ),
      ],
      _link(line, i),
      if (_statement && _lines.length > 1)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () async {
              if (await _confirm(
                    'Remove line ${i + 1}?',
                    const Text('This line will be left out when you save.'),
                    'Remove',
                  ) &&
                  mounted) {
                _change(() => _lines.remove(line));
              }
            },
            child: Text('Remove line ${i + 1}'),
          ),
        ),
    ];
    return Column(
      key: ValueKey(line.id),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: _Space.x8),
        if (_statement)
          ExpansionTile(
            key: PageStorageKey(line.id),
            tilePadding: EdgeInsets.zero,
            title: Text('Line ${i + 1}'),
            initiallyExpanded: _lines.length <= 4 || i == _lines.length - 1,
            children: fields,
          )
        else
          ...fields,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _statement ? 'Statement' : 'Manual hours';
    return PopScope<bool>(
      canPop: !_busy && !_dirty,
      onPopInvokedWithResult: _leave,
      child: Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: _busy,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(_Space.pageMargin),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _details(),
                  for (final (i, line) in _lines.indexed) _line(line, i),
                  if (_statement && _lines.length < 1000) ...[
                    const SizedBox(height: _Space.x3),
                    OutlinedButton(
                      key: const ValueKey('add-line'),
                      onPressed: () => _change(() => _lines.add(_Line())),
                      child: const Text('Add line'),
                    ),
                  ],
                  const SizedBox(height: _Space.x5),
                  if (_error case final error?) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                    const SizedBox(height: _Space.x3),
                  ],
                  FilledButton(
                    key: const ValueKey('save-hours'),
                    onPressed: _busy ? null : _save,
                    child: Text(
                      _busy
                          ? 'Saving…'
                          : _existing == null
                          ? 'Review and save'
                          : 'Review changes',
                    ),
                  ),
                  if (_existing == null ||
                      _existing!.status == EvidenceStatus.draft)
                    TextButton(
                      key: const ValueKey('draft-hours'),
                      onPressed: _busy ? null : () => _save(draft: true),
                      child: const Text('Save draft'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
