import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../data/roster_grid_import.dart';
import '../../domain/work_code_legend.dart';
import '../../platform/local_pdf_text_extractor.dart';
import '../design/studyshift_spacing.dart';

/// A read-only projection of the selected row. The review step owns all edits.
class RosterSourcePreview extends StatelessWidget {
  const RosterSourcePreview({
    super.key,
    required this.table,
    required this.row,
    required this.firstDate,
    required this.overrides,
    required this.pdf,
    required this.definitions,
  });

  final RosterGridCandidate table;
  final RosterGridRow row;
  final DateTime firstDate;
  final Map<int, DateTime> overrides;
  final Uint8List? pdf;
  final List<WorkCodeLegend> definitions;

  @override
  Widget build(BuildContext context) {
    final List<DateTime> dates;
    try {
      dates = const RosterGridImportParser().mapDates(
        table,
        firstDate,
        dateOverrides: overrides,
      );
    } on FormatException {
      return const Text('Check the date columns before previewing this row.');
    }
    final local = MaterialLocalizations.of(context);
    final issues = row.cells
        .where((cell) => cell.resolvedReading == null)
        .length;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Preview your row'),
      subtitle: Text(
        [
          if (pdf != null) 'Page ${table.page + 1}',
          '${dates.length} dates',
          if (issues > 0) '$issues to check',
        ].join(' · '),
      ),
      children: [
        for (final (i, date) in dates.indexed)
          if (i < row.cells.length)
            _cell(context, local.formatMediumDate(date), row.cells[i])
          else
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(local.formatMediumDate(date)),
              subtitle: const Text('Missing cell · check the original'),
            ),
      ],
    );
  }

  Widget _cell(BuildContext context, String date, RosterGridCell cell) {
    final printed = rosterPdfCodeForReview(cell);
    final code = cell.resolvedReading ?? printed;
    final matches = definitions.where((e) => e.code == code);
    final label = code ?? (cell.observations.isEmpty ? 'Blank' : 'Unclear');
    final details = <String>[
      if (cell.resolvedReading == null)
        printed == null ? 'Needs review' : 'PDF text · check before saving',
      if (matches.length == 1)
        for (final window in matches.single.timeWindows)
          '${_time(context, window.startMinute)} – ${_time(context, window.endMinute)}${window.endDayOffset > 0 ? " +1 day" : ""}',
      if (matches.length > 1) 'Multiple definitions',
      if (cell.requiresVisualReview) 'Check the colour marking',
    ];
    final tokens = cell.observations
        .where((t) => t.page == table.page)
        .toList();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('$date · $label'),
      subtitle: details.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: StudyShiftSpacing.x1,
              children: [for (final detail in details) Text(detail)],
            ),
      trailing: tokens.isEmpty ? null : const Icon(Icons.find_in_page_outlined),
      onTap: tokens.isEmpty
          ? null
          : () {
              final file = pdf;
              final image = file == null
                  ? null
                  : renderRosterPreview(file, table.page);
              showModalBottomSheet<void>(
                context: context,
                useSafeArea: true,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (context) => SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '$date · $label',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        if (image != null) ...[
                          const SizedBox(height: StudyShiftSpacing.x2),
                          Text(
                            'Page ${table.page + 1} · Pinch to zoom the outlined area',
                          ),
                          const SizedBox(height: StudyShiftSpacing.x2),
                          FutureBuilder<Uint8List?>(
                            future: image,
                            builder: (context, snapshot) {
                              if (snapshot.connectionState !=
                                  ConnectionState.done) {
                                return const LinearProgressIndicator();
                              }
                              final bytes = snapshot.data;
                              if (bytes == null) {
                                return const Text('Page preview unavailable');
                              }
                              // The renderer supplies a PNG. Keep its IHDR aspect
                              // ratio even before image decoding completes.
                              final header = ByteData.sublistView(bytes);
                              return AspectRatio(
                                aspectRatio:
                                    header.getUint32(16) / header.getUint32(20),
                                child: InteractiveViewer(
                                  maxScale: 18,
                                  child: CustomPaint(
                                    foregroundPainter: _EvidenceOutline(tokens),
                                    child: Image.memory(
                                      bytes,
                                      fit: BoxFit.contain,
                                      excludeFromSemantics: true,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                        const SizedBox(height: StudyShiftSpacing.x2),
                        for (final (index, token) in tokens.indexed) ...[
                          if (index > 0)
                            const Divider(height: StudyShiftSpacing.x1),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(token.text),
                            subtitle: Text(switch (token.source) {
                              RecognitionSource.pdfText => 'PDF text',
                              RecognitionSource.regionOcr => 'Region scan',
                              RecognitionSource.fullPageOcr => 'Page scan',
                              _ => 'Source reading',
                            }),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
    );
  }

  String _time(BuildContext context, int minute) =>
      TimeOfDay(hour: (minute ~/ 60) % 24, minute: minute % 60).format(context);
}

class _EvidenceOutline extends CustomPainter {
  const _EvidenceOutline(this.tokens);
  final List<OcrTextToken> tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.stroke;
    for (final t in tokens) {
      final rect = Rect.fromLTRB(
        t.left * size.width,
        t.top * size.height,
        t.right * size.width,
        t.bottom * size.height,
      );
      if (!rect.isFinite || rect.isEmpty) continue;
      canvas.drawRect(
        rect.inflate(1),
        paint
          ..color = Colors.white
          ..strokeWidth = 2,
      );
      canvas.drawRect(
        rect.inflate(1),
        paint
          ..color = Colors.deepPurple
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(_EvidenceOutline oldDelegate) =>
      oldDelegate.tokens != tokens;
}
