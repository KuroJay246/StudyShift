// Visual Review only. Use the public release to test transfers without installing.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shift_study/platform/background_update.dart';
import 'package:shift_study/platform/android_update_bridge.dart';
import 'package:shift_study/data/android_update_service.dart';
import 'package:shift_study/domain/android_release_manifest.dart';
import 'package:shift_study/presentation/screens/app_update_page.dart';

@pragma('vm:entry-point')
Future<void> downloadStudyShiftUpdate(List<String> args) =>
    runUpdateWorker(args);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final device = await const AndroidUpdateBridge().readDeviceProfile();
  if (device.packageName != 'app.shiftstudy.mobile.visualreview') {
    throw StateError('Visual Review only');
  }
  final response = await http.get(AndroidUpdateService.releaseManifestUri);
  final release = AndroidReleaseManifest.parse(jsonDecode(response.body));
  runApp(
    ProviderScope(
      child: MaterialApp(
        home: AppUpdatePage(
          initialDevice: device,
          initialResult: AndroidUpdateCheckResult(
            AndroidUpdateStatus.updateAvailable,
            release: release,
          ),
        ),
      ),
    ),
  );
}
