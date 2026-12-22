import 'dart:io';

// The parent terminates this process while the destination is still open.
Future<void> main(List<String> arguments) async {
  final bytes = await stdin.expand((chunk) => chunk).toList();
  final file = await File(arguments.single).open(mode: FileMode.write);
  final midpoint = bytes.length ~/ 2;
  await file.writeFrom(bytes, 0, midpoint);
  await file.flush();
  stdout.writeln('partial');
  await stdout.flush();
  await Future<void>.delayed(const Duration(seconds: 20));
  await file.writeFrom(bytes, midpoint);
  await file.close();
}
