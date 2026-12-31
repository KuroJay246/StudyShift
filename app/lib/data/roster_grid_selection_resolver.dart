import 'roster_grid_import.dart';

/// Resolves a reviewer's explicit roster-table and person-row choices.
///
/// OCR only proposes table geometry. This resolver never guesses which table
/// or person is the owner's, and it preserves unreadable cells for review.
class RosterGridSelectionResolver {
  const RosterGridSelectionResolver({
    this._parser = const RosterGridImportParser(),
  });

  final RosterGridImportParser _parser;

  /// Returns all pages only when the selected person's row can be identified
  /// uniquely on every page and the printed dates form one continuous range.
  /// A null result means the pages must be reviewed separately.
  List<RosterGridPageSelection>? resolveContiguousPagesForPerson({
    required RosterGridDetection detection,
    required int candidateIndex,
    required int selectedRowIndex,
    required DateTime firstDate,
    Map<int, DateTime> dateOverrides = const {},
  }) {
    if (candidateIndex < 0 || candidateIndex >= detection.candidates.length) {
      return null;
    }
    final chosen = detection.candidates[candidateIndex];
    if (selectedRowIndex < 0 || selectedRowIndex >= chosen.rows.length) {
      return null;
    }
    final chosenRow = chosen.rows[selectedRowIndex];
    if (chosenRow.labelNeedsReview) return null;
    String key(String value) =>
        value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    final personKey = key(chosenRow.label);
    if (personKey.isEmpty) return null;

    final pages = <RosterGridPageSelection>[];
    final seenPages = <int>{};
    for (var index = 0; index < detection.candidates.length; index++) {
      final table = detection.candidates[index];
      if (!seenPages.add(table.page) ||
          table.columns.isEmpty ||
          table.columns.any((column) => column.needsDateConfirmation)) {
        return null;
      }
      // An explicit ID must match on every page. Count all rows carrying
      // that ID before checking names so conflicting labels cannot be hidden
      // by filtering first. Name-only grids keep the unique-name fallback.
      final id = chosenRow.staffId;
      final matchingRows = table.rows.indexed.where((entry) {
        final row = entry.$2;
        return id == null
            ? !row.labelNeedsReview && key(row.label) == personKey
            : row.staffId == id;
      }).take(2).toList(growable: false);
      if (matchingRows.length != 1) return null;
      final (rowIndex, match) = matchingRows.single;
      if (match.staffId != id ||
          match.labelNeedsReview ||
          key(match.label) != personKey) {
        return null;
      }
      final firstColumn = table.columns.first;
      final pageFirstDate = index == candidateIndex
          ? firstDate
          : firstColumn.year != null && firstColumn.month != null
          ? DateTime(
              firstColumn.year!,
              firstColumn.month!,
              firstColumn.dayNumber,
            )
          : null;
      if (pageFirstDate == null) return null;
      try {
        pages.add(
          RosterGridPageSelection(
            candidateIndex: index,
            rowIndex: rowIndex,
            selection: resolve(
              detection: detection,
              candidateIndex: index,
              selectedRowIndex: rowIndex,
              firstDate: pageFirstDate,
              dateOverrides: index == candidateIndex ? dateOverrides : const {},
            ),
          ),
        );
      } on FormatException {
        return null;
      }
    }
    pages.sort(
      (a, b) => a.selection.cells.first.date.compareTo(
        b.selection.cells.first.date,
      ),
    );
    DateTime? previousDate;
    for (final page in pages) {
      for (final cell in page.selection.cells) {
        final date = DateTime.utc(cell.date.year, cell.date.month, cell.date.day);
        if (previousDate != null &&
            date.difference(previousDate).inDays != 1) {
          return null;
        }
        previousDate = date;
      }
    }
    return List.unmodifiable(pages);
  }

  RosterGridSelection resolve({
    required RosterGridDetection detection,
    required int candidateIndex,
    required int selectedRowIndex,
    required DateTime firstDate,
    Map<int, DateTime> dateOverrides = const {},
    bool allowWeekdayMismatch = false,
  }) {
    if (candidateIndex < 0 || candidateIndex >= detection.candidates.length) {
      throw const FormatException('Select one of the detected roster tables.');
    }
    final table = detection.candidates[candidateIndex];
    if (selectedRowIndex < 0 || selectedRowIndex >= table.rows.length) {
      throw const FormatException('Select a person row from the roster table.');
    }
    for (var index = 0; index < table.columns.length; index++) {
      if (table.columns[index].needsDateConfirmation &&
          !dateOverrides.containsKey(index)) {
        throw const FormatException(
          'Confirm the date for each recovered roster column before continuing.',
        );
      }
    }
    final dates = _parser.mapDates(
      table,
      firstDate,
      dateOverrides: dateOverrides,
      allowWeekdayMismatch: allowWeekdayMismatch,
    );
    final row = table.rows[selectedRowIndex];
    final cells = List.generate(dates.length, (columnIndex) {
      if (columnIndex >= row.cells.length) {
        return RosterGridSelectionCell(
          date: dates[columnIndex],
          rawCode: '',
          needsReview: true,
        );
      }
      final cell = row.cells[columnIndex];
      return RosterGridSelectionCell(
        date: dates[columnIndex],
        rawCode: cell.text.trim(),
        visualMeaning: cell.visualMeaning,
        needsReview:
            cell.isAmbiguous ||
            (cell.text.trim().isEmpty &&
                !isExplicitNoScheduleItemMeaning(cell.visualMeaning)) ||
            cell.requiresVisualReview,
        requiresVisualReview: cell.requiresVisualReview,
        alternatives: cell.alternatives,
      );
    });
    return RosterGridSelection(
      page: table.page,
      personLabel: row.label.trim(),
      cells: List.unmodifiable(cells),
    );
  }
}

class RosterGridPageSelection {
  const RosterGridPageSelection({
    required this.candidateIndex,
    required this.rowIndex,
    required this.selection,
  });

  final int candidateIndex;
  final int rowIndex;
  final RosterGridSelection selection;
}

class RosterGridSelection {
  const RosterGridSelection({
    required this.page,
    required this.personLabel,
    required this.cells,
  });

  final int page;
  final String personLabel;
  final List<RosterGridSelectionCell> cells;
}

class RosterGridSelectionCell {
  const RosterGridSelectionCell({
    required this.date,
    required this.rawCode,
    required this.needsReview,
    this.visualMeaning,
    this.requiresVisualReview = false,
    this.alternatives = const [],
  });

  final DateTime date;
  final String rawCode;
  final bool needsReview;
  final String? visualMeaning;
  final bool requiresVisualReview;
  final List<RosterReadingAlternative> alternatives;
}

/// True only when the document's own explicit legend says that the cell
/// represents no schedule item. A visually blank or unmapped cell stays in
/// review.
bool isExplicitNoScheduleItemMeaning(String? meaning) =>
    meaning != null &&
    RegExp(r'\bno\s+schedule\s+item\b', caseSensitive: false).hasMatch(meaning);

/// Code definitions can explain a confirmed cell, but cannot prove which
/// physical date column an ambiguous reading belongs to. Keep every uncertain
/// cell in review until the user confirms or corrects it.
bool canAutomaticallyResolveRosterCodeCell(RosterGridSelectionCell cell) =>
    !cell.requiresVisualReview && !cell.needsReview;

/// A code correction and a visual-meaning decision are separate confirmations.
/// A recognized or corrected code cannot silently resolve an unknown fill.
bool canResolveRosterCellReview({
  required String? correctedCode,
  required bool excluded,
  required bool requiresVisualReview,
  required bool visualReviewConfirmed,
}) {
  if (excluded) return true;
  if (correctedCode?.trim().isNotEmpty != true) return false;
  return !requiresVisualReview || visualReviewConfirmed;
}
