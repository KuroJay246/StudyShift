import 'package:flutter/material.dart';

/// Shows the app's authoritative privacy explanation from About and Settings.
Future<void> showPrivacyInformationDialog(BuildContext context) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your data stays on your device'),
        content: const SingleChildScrollView(
          child: Text(
            'StudyShift stores your schedule and preferences in this app’s private storage and works offline. Smart Import reads documents on your device. Google says ML Kit does not send the document or recognized roster text to Google, but the SDK may send technical metrics such as device and app details, processing time, and image size. The exact metrics for the version included with StudyShift are not fully itemized publicly.\n\nStudyShift does not automatically upload schedule records or roster documents. If you choose to share the diagnostic summary, review it first; it contains app and device compatibility details and excludes schedule entries, names, imported files, database contents, and credentials. Encrypted backups are created only when you choose to create one.',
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
