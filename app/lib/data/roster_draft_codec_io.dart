import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const _maxExpanded = 8 * 1024 * 1024;

// Keep URI, document identity, receipts and decisions visible to the
// existing draft lifecycle. Only compress the repetitive position matrix.
String packRosterDraft(String encoded) {
  final envelope = jsonDecode(encoded) as Map;
  final state = envelope['state'] as Map;
  final grid = utf8.encode(jsonEncode(state['rosterDetection']));
  if (grid.length > _maxExpanded) throw const FormatException();
  state['rosterDetection'] = base64Encode(gzip.encode(grid));
  envelope['version'] = 2;
  envelope['encoding'] = 'roster-gzip-v1';
  return jsonEncode(envelope);
}

Map<String, dynamic> unpackRosterDraft(String packed) {
  try {
    final sink = _BoundedBytes();
    final decoder = gzip.decoder.startChunkedConversion(sink);
    decoder.add(base64Decode(packed));
    decoder.close();
    final grid = jsonDecode(utf8.decode(sink.data.takeBytes()));
    if (grid is Map<String, dynamic> && grid['candidates'] is List) return grid;
  } on Exception {
    throw const FormatException('Unreadable roster checkpoint.');
  }
  throw const FormatException('Invalid roster checkpoint.');
}

class _BoundedBytes implements Sink<List<int>> {
  final data = BytesBuilder(copy: true);

  @override
  void add(List<int> bytes) {
    if (bytes.length > _maxExpanded - data.length) throw const FormatException();
    data.add(bytes);
  }

  @override
  void close() {}
}
