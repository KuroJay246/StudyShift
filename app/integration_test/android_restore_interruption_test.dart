import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/backup_restore_process_death_worker.dart' as worker;

// Run only in disposable Android Review sessions. Build with a fresh
// --dart-define=RESTORE_PROBE_ID=<alphanumeric run ID>. After the first
// launch, wait for the active marker in the package cache, stop the process
// externally, then launch again. Only the second process can write verified.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const id = String.fromEnvironment('RESTORE_PROBE_ID');
  testWidgets(
    'Android restores the previous SQLite state after interrupted Replace',
    (tester) async {
      expect(kDebugMode && Platform.isAndroid && appFlavor == 'review', isTrue);
      expect(RegExp(r'^[a-zA-Z0-9]{8,32}$').hasMatch(id), isTrue);
      final root = Directory('${Directory.systemTemp.path}/restore-probe-$id');
      final file = File('${root.path}/synthetic.sqlite');
      final barrier = File('${root.path}/active');
      final verified = File('${root.path}/verified');
      if (!await root.exists()) {
        await root.create();
        await worker.seedOriginalState(file);
        await worker.pauseReplaceRestore(file, barrier);
        fail('The replacement was not interrupted.');
      }
      expect(await verified.exists(), isFalse);
      expect(await barrier.readAsString(), 'replace-transaction-active');
      expect(await file.exists(), isTrue);
      await worker.verifyOriginalState(file);
      await verified.writeAsString('rollback-verified', flush: true);
    },
    skip: id.isEmpty,
  );
}
