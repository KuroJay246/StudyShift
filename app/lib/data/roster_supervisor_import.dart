import '../domain/supervisor_profile.dart';
import '../domain/supervisor_roster_parser.dart';
import 'roster_grid_import.dart';

/// Reads supervisor names only from explicitly labeled, positioned OCR
/// sections. OCR text order can interleave table columns, so plain flattened
/// text is deliberately not used for scanned rosters.
class RosterSupervisorImportParser {
  const RosterSupervisorImportParser();

  static final _nameWord = RegExp(r"^[A-Za-zÀ-ÖØ-öø-ÿ][A-Za-zÀ-ÖØ-öø-ÿ'’.-]*$");
  static final _timeOrNumber = RegExp(
    r'\d|\b(?:AM|PM)\b',
    caseSensitive: false,
  );
  static const _nonNames = {
    'name',
    'names',
    'supervisor',
    'supervisors',
    'acting',
    'permanent',
    'employee',
    'employees',
    'staff',
    'roster',
    'shift',
    'legend',
    'code',
    'codes',
    'assignment',
    'assignments',
    'flight',
    'flights',
    'early',
    'afternoon',
    'morning',
    'duty',
    'split',
    'off',
  };

  List<ParsedSupervisorRosterEntry> parse(List<OcrTextToken> tokens) {
    if (tokens.isEmpty || tokens.length > 50000) return const [];
    final rowsByPage = <int, List<_OcrRow>>{};
    for (final page in tokens.map((token) => token.page).toSet()) {
      rowsByPage[page] = _groupRows(
        tokens.where((token) => token.page == page),
      );
    }

    final sections = <_SupervisorSection>[];
    for (final entry in rowsByPage.entries) {
      for (final row in entry.value) {
        for (final heading in _headings(row.tokens)) {
          sections.add(
            _SupervisorSection(
              page: entry.key,
              row: row,
              centerX: heading.$1,
              type: heading.$2,
            ),
          );
        }
      }
    }
    if (sections.isEmpty) return const [];

    final parsed = <ParsedSupervisorRosterEntry>[];
    final seen = <String>{};
    for (final section in sections) {
      final pageRows = rowsByPage[section.page]!;
      final siblings =
          sections
              .where(
                (candidate) =>
                    candidate.page == section.page &&
                    (candidate.row.centerY - section.row.centerY).abs() <= .012,
              )
              .toList()
            ..sort((a, b) => a.centerX.compareTo(b.centerX));
      final siblingIndex = siblings.indexOf(section);
      final left = siblingIndex == 0
          ? 0.0
          : (siblings[siblingIndex - 1].centerX + section.centerX) / 2;
      final right = siblingIndex == siblings.length - 1
          ? 1.0
          : (section.centerX + siblings[siblingIndex + 1].centerX) / 2;

      for (final row in pageRows.where(
        (row) => row.centerY > section.row.centerY,
      )) {
        final rowTokens = row.tokens
            .where((token) => token.centerX >= left && token.centerX < right)
            .toList(growable: false);
        if (rowTokens.isEmpty) continue;
        if (_headings(rowTokens).isNotEmpty) break;
        final text = _rowText(rowTokens);
        if (_isSectionBoundary(text)) break;
        final name = _personName(rowTokens);
        if (name == null) continue;
        // A repeated display name in two separately labeled sections may
        // represent a role change (or an OCR ambiguity). Do not silently keep
        // whichever role happened to be encountered first.
        final key = '${name.toLowerCase()}|${section.type.name}';
        if (seen.add(key)) {
          parsed.add(
            ParsedSupervisorRosterEntry(name: name, type: section.type),
          );
        }
      }
    }
    return List.unmodifiable(parsed);
  }

  List<(double, SupervisorType)> _headings(List<OcrTextToken> row) {
    final sorted = [...row]..sort((a, b) => a.left.compareTo(b.left));
    final result = <(double, SupervisorType)>[];
    for (var start = 0; start < sorted.length; start++) {
      for (
        var length = 1;
        length <= 3 && start + length <= sorted.length;
        length++
      ) {
        final text = sorted
            .skip(start)
            .take(length)
            .map((token) => token.text)
            .join(' ')
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z ]'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        final type = switch (text) {
          'permanent supervisor' ||
          'permanent supervisors' => SupervisorType.permanent,
          'acting supervisor' || 'acting supervisors' => SupervisorType.acting,
          _ => null,
        };
        if (type != null) {
          final group = sorted.skip(start).take(length).toList();
          result.add((group.map((token) => token.centerX).average, type));
          start += length - 1;
          break;
        }
      }
    }
    return result;
  }

  String? _personName(List<OcrTextToken> row) {
    final raw = _rowText(row);
    if (raw.isEmpty || _timeOrNumber.hasMatch(raw)) return null;
    final words = raw
        .replaceAll(RegExp(r"[^A-Za-zÀ-ÖØ-öø-ÿ'’.-]+"), ' ')
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    // Preserve repeated components exactly. Without source-level evidence that
    // two observations overlap, removing a repeated surname can corrupt a real
    // name. The import review can expose questionable spellings for correction.
    if (words.length < 2 || words.length > 5) return null;
    if (words.any(
      (word) =>
          !_nameWord.hasMatch(word) || _nonNames.contains(word.toLowerCase()),
    )) {
      return null;
    }
    return words
        .map((word) => word.replaceAll(RegExp(r"[.!?]+$"), ''))
        .where((word) => word.isNotEmpty)
        .join(' ');
  }

  bool _isSectionBoundary(String text) {
    final normalized = text.toLowerCase().replaceAll(RegExp(r'[^a-z ]'), ' ');
    final compact = normalized.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (_timeOrNumber.hasMatch(text)) return true;
    return const [
      'shift legend',
      'shift legends',
      'shift codes',
      'code definitions',
      'flight assignments',
      'assignments',
      'employee roster',
      'staff roster',
      'work schedule',
      'roster',
    ].any(compact.contains);
  }

  String _rowText(Iterable<OcrTextToken> tokens) => tokens
      .map((token) => token.text.trim())
      .where((text) => text.isNotEmpty)
      .join(' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  List<_OcrRow> _groupRows(Iterable<OcrTextToken> source) {
    final tokens = [...source]..sort((a, b) => a.centerY.compareTo(b.centerY));
    if (tokens.isEmpty) return const [];
    final rows = <_OcrRow>[];
    var current = <OcrTextToken>[tokens.first];
    var centerY = tokens.first.centerY;
    var height = (tokens.first.bottom - tokens.first.top).abs();
    for (final token in tokens.skip(1)) {
      final tokenHeight = (token.bottom - token.top).abs();
      final tolerance = ((height + tokenHeight) / 2).clamp(.002, .012);
      if ((token.centerY - centerY).abs() > tolerance) {
        rows.add(_row(current));
        current = <OcrTextToken>[];
      }
      current.add(token);
      centerY = current.map((item) => item.centerY).average;
      height = current.map((item) => (item.bottom - item.top).abs()).average;
    }
    rows.add(_row(current));
    return rows;
  }

  _OcrRow _row(List<OcrTextToken> tokens) {
    final sorted = [...tokens]..sort((a, b) => a.left.compareTo(b.left));
    return _OcrRow(sorted, sorted.map((token) => token.centerY).average);
  }
}

class _OcrRow {
  const _OcrRow(this.tokens, this.centerY);

  final List<OcrTextToken> tokens;
  final double centerY;
}

class _SupervisorSection {
  const _SupervisorSection({
    required this.page,
    required this.row,
    required this.centerX,
    required this.type,
  });

  final int page;
  final _OcrRow row;
  final double centerX;
  final SupervisorType type;
}

extension on Iterable<double> {
  double get average => reduce((left, right) => left + right) / length;
}
