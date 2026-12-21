import 'dart:io';

import 'package:qr/qr.dart';

void main(List<String> args) {
  final uri = args.length == 1 ? Uri.tryParse(args.single) : null;
  if (uri == null ||
      !uri.hasAuthority ||
      !{'http', 'https'}.contains(uri.scheme)) {
    stderr.writeln('Usage: dart run tool/print_web_preview_qr.dart <http-url>');
    exitCode = 64;
    return;
  }

  final url = args.single;
  final code = QrCode.fromData(
    data: url,
    errorCorrectLevel: QrErrorCorrectLevel.M,
  );
  final image = QrImage(code);
  const quietZone = 4;

  stdout.writeln('Scan this code on your iPad (same Wi-Fi network):');
  for (var row = -quietZone; row < image.moduleCount + quietZone; row++) {
    final line = StringBuffer();
    for (
      var column = -quietZone;
      column < image.moduleCount + quietZone;
      column++
    ) {
      final dark =
          row >= 0 &&
          column >= 0 &&
          row < image.moduleCount &&
          column < image.moduleCount &&
          image.isDark(row, column);
      // ANSI background blocks keep the code scannable on either light or
      // dark terminal themes. The quiet zone remains white around all edges.
      line
        ..write(dark ? '\u001b[40m' : '\u001b[47m')
        ..write('  ');
    }
    stdout.writeln('${line.toString()}\u001b[0m');
  }
  stdout.writeln('\u001b[0m$url');
}
