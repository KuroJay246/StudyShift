import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

Future<void> main() => integrationDriver(
  onScreenshot:
      (
        String screenshotName,
        List<int> screenshotBytes, [
        Map<String, Object?>? _,
      ]) async {
        final safeName = screenshotName.replaceAll(
          RegExp(r'[^A-Za-z0-9_-]'),
          '_',
        );
        final outputDirectory =
            Platform.environment['QA_SCREENSHOT_OUTPUT_DIR'] ??
            '${Directory.current.path}${Platform.pathSeparator}'
                'build${Platform.pathSeparator}qa${Platform.pathSeparator}'
                'phase-a-current-source-20261214-62117-route-acceptance'
                '${Platform.pathSeparator}runtime-captures';
        final output = File(
          '$outputDirectory${Platform.pathSeparator}$safeName.png',
        );
        await output.parent.create(recursive: true);
        await output.writeAsBytes(screenshotBytes, flush: true);
        return true;
      },
);
