# StudyShift for Android

Use Flutter with the Dart version specified in pubspec.yaml and an Android SDK. From this directory, run the following with an isolated emulator selected.

```sh
flutter pub get
flutter test
flutter run --flavor review
```

Use synthetic fixtures from test/fixtures for roster and recovery checks. Review uses a separate Android package. Local database files and backup passphrases belong outside the repository.

## How changes travel through the app

```mermaid
flowchart TD
  Editor[Add or edit] --> Save[Save local schedule]
  Import[Smart Import review] --> Save
  Save --> Views[Today, Calendar and enabled planner tabs]
  Views --> Detail[Detail for one occurrence]
  Detail -->|Start, pause, resume or finish| Time[Session intervals and completion]
  Time --> Views
  Time --> Facts[Hours breakdown]
  Save --> Facts
  Facts -->|Explicit assignment and profile| Estimate[Optional estimate]
  Facts --> Review[Compare matching dates and units]
  Estimate --> Review
  Evidence[Manual records and statements] --> Review
  Save --> Sync[Refresh widgets and reminders]
  Time --> Sync
```

A shift is identified by item ID and occurrence date. Directory links can refer to several operations without creating extra shifts. Preserve the saved roster when a person works through a split. [Tracked time](lib/domain/tracked_roster.dart) partitions actual intervals into work inside and outside the roster. The [estimate](lib/application/pay_estimate.dart) requires an explicit assignment and rule revision. Manual records and statement lines never create time entries.

[Foreground sync](lib/application/dependencies.dart) and [background refill](lib/platform/reminder_refill.dart) must agree on completed dates. A pending alarm does not prove delivery. A backup contains user-owned work history and applicable evidence, while device preferences stay local.

## Source contracts

<!-- source-contracts:start -->
| Boundary | Current source | Authority |
| --- | --- | --- |
| Local database | Schema 35 | [Drift migrations](lib/data/schedule_database.dart) |
| Encrypted backup | ordinary 11, payFlags 12, hourEvidence 13, payProfile 14, association 15 | [Payload selection by content](lib/data/schedule_backup.dart) |
| Home widgets | Writer 8, Android reads 4 through 8 | [Snapshot](lib/platform/widget_snapshot.dart) |
| Local reminders | Up to 60 pending, 32-day horizon | [Planner](lib/platform/local_reminders.dart) |
| Android API | Minimum 26, target 36, compile 36 | [Gradle](android/app/build.gradle.kts) |
| Direct feed | Manifest schema 2 | [Local distribution record](../distribution-site/release.json) |
<!-- source-contracts:end -->

Run `python tool/check-studyshift-docs.py` from the repository root after changes to these boundaries. Use `--write` to refresh only the table after reviewing the source. The check also compares component dimensions with the design tokens and the Flutter widget schema with the Android reader. It runs offline. Test migrations and restore behavior separately.

## Release builds

The personal flavor requires the private signing configuration. Release builds take their version name and code from the release workflow. Do not infer the installed or published version from pubspec.yaml. Verify package, signing identity, version, size and checksum before distributing a signed build. Publishing is a separate step.
