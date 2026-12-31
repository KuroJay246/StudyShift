import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/local_diagnostic_report.dart';
import 'package:shift_study/presentation/screens/app_diagnostics_page.dart';
import 'package:shift_study/platform/android_update_bridge.dart';
import 'package:shift_study/platform/app_version_bridge.dart';
import 'package:shift_study/platform/notification_settings_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const notificationChannel = MethodChannel(
    'test.studyshift/notification_settings',
  );

  testWidgets('shows a reviewable privacy-safe report and copies on request', (
    tester,
  ) async {
    final copied = <String>[];
    final report = LocalDiagnosticReport(
      appVersion: const InstalledAppVersion(name: '0.4.1-review', code: 62004),
      platform: 'Linux',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AppDiagnosticsPage(
          initialReport: Future.value(report),
          copyText: (value) async => copied.add(value),
        ),
      ),
    );
    await tester.pump();

    final reportText = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .data!;
    expect(reportText, contains('StudyShift diagnostic summary'));
    expect(reportText, contains('App version: 0.4.1-review'));
    expect(reportText, contains('Version code: 62004'));
    expect(reportText, contains('Crash reporting: Off'));
    expect(reportText, contains('Schedule and personal data: Not included'));
    expect(reportText, isNot(contains('Jordan')));
    expect(reportText, isNot(contains('signingCertificate')));
    await tester.scrollUntilVisible(
      find.text('No crash logs are available to share'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('No crash logs are available to share'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Copy diagnostic summary'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Copy diagnostic summary'));
    await tester.tap(find.text('Copy diagnostic summary'));
    await tester.pump();
    expect(copied, [report.text]);
    expect(find.text('Diagnostic summary copied.'), findsOneWidget);
  });

  testWidgets('Android diagnostic gates stay distinct at large text', (
    tester,
  ) async {
    const size = Size(320, 720);
    const bar = FakeViewPadding(bottom: 48);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..viewPadding = bar
      ..padding = bar;
    addTearDown(tester.view.reset);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const report = LocalDiagnosticReport(
      appVersion: InstalledAppVersion(name: 'test', code: 1),
      platform: 'Android',
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: 2,
          maxScaleFactor: 2,
          child: child!,
        ),
        home: AppDiagnosticsPage(
          initialReport: Future.value(report),
          initialNotificationDiagnostics:
              AndroidNotificationDiagnostics.fromPlatformValue({
                'notificationsEnabled': false,
                'reminderChannelExists': true,
                'reminderChannelEnabled': true,
                'exactAlarmsAllowed': null,
              }),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Notifications & permissions'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      find.ancestor(
        of: find.text('Notifications & permissions'),
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.header == true,
        ),
      ),
      findsWidgets,
    );
    expect(find.text('Channel on, app notifications blocked'), findsOneWidget);
    expect(find.text('Status unavailable'), findsOneWidget);
    expect(find.text('Review exact alarm access'), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -6000));
    await tester.pumpAndSettle();
    final last = find.textContaining('This build does not collect');
    expect(tester.getBottomLeft(last).dy, lessThan(size.height - bar.bottom));
    debugDefaultTargetPlatformOverride = null;
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows Android notification and reminder settings status', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = <String>[];
    final pageScrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationChannel, (call) async {
          calls.add(call.method);
          return switch (call.method) {
            'notificationDiagnostics' => {
              'notificationsEnabled': false,
              'reminderChannelExists': true,
              'reminderChannelEnabled': false,
              'exactAlarmsAllowed': false,
              'backgroundRestricted': true,
              'powerSaveMode': false,
              'locationEnabled': true,
              'approximateLocationAllowed': false,
            },
            'openNotificationSettings' || 'openExactAlarmSettings' => true,
            _ => null,
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(notificationChannel, null),
    );
    final report = LocalDiagnosticReport(
      appVersion: const InstalledAppVersion(name: '0.4.1-review', code: 62007),
      platform: 'Android',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AppDiagnosticsPage(
          initialReport: Future.value(report),
          notificationBridge: const NotificationSettingsBridge(
            channel: notificationChannel,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('App notifications'), findsOneWidget);
    expect(find.text('Blocked'), findsOneWidget);
    expect(find.text('Turned off in Android settings'), findsOneWidget);
    expect(
      find.text('Not allowed; Android may delay reminders'),
      findsOneWidget,
    );
    expect(find.text('Open notification settings'), findsOneWidget);
    expect(find.text('Review exact alarm access'), findsOneWidget);
    expect(
      find.text('Restricted by Android\nPower saving off'),
      findsOneWidget,
    );
    expect(
      find.text('Device location on\nApproximate access not granted'),
      findsOneWidget,
    );
    expect(report.text, isNot(contains('Restricted by Android')));
    expect(report.text, isNot(contains('Approximate access')));

    await tester.scrollUntilVisible(
      find.text('Open notification settings'),
      240,
      scrollable: pageScrollable,
    );
    await tester.ensureVisible(find.text('Open notification settings'));
    await tester.tap(find.text('Open notification settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Review exact alarm access'),
      240,
      scrollable: pageScrollable,
    );
    await tester.ensureVisible(find.text('Review exact alarm access'));
    await tester.tap(find.text('Review exact alarm access'));
    await tester.pumpAndSettle();

    expect(calls, [
      'notificationDiagnostics',
      'openNotificationSettings',
      'openExactAlarmSettings',
    ]);
    debugDefaultTargetPlatformOverride = null;
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  test('Android report includes compatibility fields but excludes signer', () {
    final signer = 'A' * 64;
    final report = LocalDiagnosticReport(
      appVersion: InstalledAppVersion(
        name: '0.4.1-review',
        code: 62004,
        packageName: 'app.shiftstudy.mobile.review',
        signingCertificateSha256: signer,
      ),
      platform: 'Android',
      androidProfile: AndroidUpdateDeviceProfile(
        packageName: 'app.shiftstudy.mobile.review',
        versionName: '0.4.1-review',
        versionCode: 62004,
        signingCertificateSha256: signer,
        sdk: 36,
        supportedAbis: const ['arm64-v8a', 'x86_64'],
      ),
    );

    expect(report.text, contains('Platform: Android'));
    expect(report.text, contains('Android API: 36'));
    expect(report.text, contains('Supported architectures: arm64-v8a, x86_64'));
    expect(report.text, isNot(contains('app.shiftstudy.mobile.review')));
    expect(report.text, isNot(contains(signer)));
  });
}
