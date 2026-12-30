import 'package:flutter/material.dart';

import '../../application/usage_count.dart';

/// Shows the app's authoritative privacy explanation from About and Settings.
Future<void> showPrivacyInformationDialog(BuildContext context) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your data stays on your device'),
        content: SingleChildScrollView(
          child: Text(
            'StudyShift stores your schedule and preferences in this app’s '
            'private storage and works offline. Smart Import reads documents '
            'on your device. Text recognition uses a bundled offline model. '
            'The document and recognized text stay on your device.\n\n'
            'StudyShift schedules reminders on this device. Notification '
            'previews can show event names and times, even on your lock '
            'screen. For generic reminders, turn on “Hide sensitive '
            'notification content” in Security & privacy.\n\n'
            'Weather is optional. Open-Meteo receives place searches and '
            'forecast coordinates. With your permission, “Follow my location” '
            'uses your approximate location only while StudyShift is open. '
            'Android may use a geocoding service to name the area. '
            'Choose a fixed place to stop following.\n\n'
            'The direct Android version can check GitHub Pages for updates '
            'automatically. If you choose to download an update, the app '
            'gets it from Google Drive. These services see your IP address '
            'when you connect.\n\n'
            'StudyShift does not automatically upload schedule records or '
            'roster documents. If you choose to share the diagnostic summary, '
            'review it first. It contains app and device compatibility details '
            'and excludes schedule entries, names, imported files, database '
            'contents, and credentials. Encrypted backups are created only '
            'when you choose to create one.'
            '${usageAvailable ? "\n\nOptional monthly counts send a new random code each month to StudyShift via Cloudflare. The service sees the connecting IP address. Separately, you can report first opens after installation or update, including the current build. This sends the month, build number, install or update status and a separate random code per build via Cloudflare. Both counters discard random codes the following month and keep totals. Turn this off in Security & privacy." : ""}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
