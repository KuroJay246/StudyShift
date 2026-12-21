import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../domain/schedule.dart';
import '../../platform/web_browser_adapter.dart';
import '../../platform/web_preview_environment.dart';
import '../design/studyshift_spacing.dart';

class WebPreviewDiagnosticsPage extends ConsumerStatefulWidget {
  const WebPreviewDiagnosticsPage({super.key});

  @override
  ConsumerState<WebPreviewDiagnosticsPage> createState() =>
      _WebPreviewDiagnosticsPageState();
}

class _WebPreviewDiagnosticsPageState
    extends ConsumerState<WebPreviewDiagnosticsPage> {
  bool _working = false;

  Future<void> _changeSampleData({required bool add}) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final repository = ref.read(scheduleRepositoryProvider);
      if (add) {
        final date = CivilDate.fromDateTime(DateTime.now()).addDays(1);
        final zone = WebBrowserAdapter.localIanaTimeZone;
        await repository.save(
          ScheduleItem(
            id: 'web-preview-sample-work',
            kind: ScheduleKind.work,
            title: 'Preview shift',
            startDate: date,
            intervals: [
              EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
            ],
            timeZoneId: zone,
            employerName: 'Example workplace',
            code: 'D1',
            workCategory: WorkCategory.shift,
          ),
        );
        await repository.save(
          ScheduleItem(
            id: 'web-preview-sample-class',
            kind: ScheduleKind.classSession,
            title: 'Preview class',
            startDate: date.addDays(1),
            intervals: [
              EventInterval.sameDay(
                startMinute: 10 * 60,
                endMinute: 11 * 60 + 30,
              ),
            ],
            timeZoneId: zone,
            location: 'Example classroom',
          ),
        );
        await repository.save(
          ScheduleItem(
            id: 'web-preview-sample-personal',
            kind: ScheduleKind.personal,
            title: 'Personal planning',
            startDate: date.addDays(2),
            intervals: [
              EventInterval.sameDay(startMinute: 18 * 60, endMinute: 19 * 60),
            ],
            timeZoneId: zone,
          ),
        );
      } else {
        for (final id in _sampleIds) {
          await repository.delete(id);
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              add ? 'Example schedule added.' : 'Example schedule removed.',
            ),
          ),
        );
      }
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update example schedule: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  static const _sampleIds = [
    'web-preview-sample-work',
    'web-preview-sample-class',
    'web-preview-sample-personal',
  ];

  @override
  Widget build(BuildContext context) {
    final width = WebBrowserAdapter.viewportWidth;
    final height = WebBrowserAdapter.viewportHeight;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Web preview diagnostics')),
      body: ListView(
        padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
        children: [
          Text('Local development preview', style: textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'This browser uses its own local database. Android app data is separate.',
          ),
          const SizedBox(height: 20),
          Card(
            child: Column(
              children: [
                _DiagnosticRow('Build', WebPreviewEnvironment.displayedVersion),
                _DiagnosticRow('Local address', WebBrowserAdapter.origin),
                _DiagnosticRow(
                  'Browser time zone',
                  WebBrowserAdapter.localIanaTimeZone,
                ),
                _DiagnosticRow(
                  'Window size',
                  '${width.round()} × ${height.round()} px',
                ),
                _DiagnosticRow(
                  'Secure browser context',
                  WebBrowserAdapter.isSecureContext
                      ? 'Available'
                      : 'Not available on this local HTTP address',
                ),
                _DiagnosticRow('Database', WebPreviewEnvironment.databaseName),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text('Example data', style: textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text(
            'Add sample work, class and personal events for layout checks. These use generic example details and can be removed here.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              FilledButton.icon(
                onPressed: _working ? null : () => _changeSampleData(add: true),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add example schedule'),
              ),
              OutlinedButton.icon(
                onPressed: _working
                    ? null
                    : () => _changeSampleData(add: false),
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Remove example schedule'),
              ),
            ],
          ),
          if (_working) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 24),
          Text('Browser limits', style: textTheme.titleMedium),
          const SizedBox(height: 8),
          const Text(
            'ICS, CSV and XLSX files can be selected locally. PDF and image recognition, Android notifications, Clock handoff, launcher widgets and native calendar insertion remain Android-only in this preview.',
          ),
          const SizedBox(height: 8),
          const Text(
            'Hot reload updates source changes served by the local Flutter process. A full restart may be needed after changes to app initialization or platform setup.',
          ),
        ],
      ),
    );
  }
}

class _DiagnosticRow extends StatelessWidget {
  const _DiagnosticRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    title: Text(label),
    subtitle: SelectableText(value),
  );
}
