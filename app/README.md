# StudyShift for Android

Use Flutter with the Dart version specified in pubspec.yaml and an Android SDK. From this directory, run the following with an isolated emulator selected.

```sh
flutter pub get
flutter test
flutter run --flavor review
```

Use synthetic fixtures from test/fixtures for roster and recovery checks. Review uses a separate Android package. Local database files and backup passphrases belong outside the repository.

## Release builds

The personal flavor requires the private signing configuration. Release builds take their version name and code from the release workflow. For the v0.4.8 source checkpoint the overrides were `--build-name=0.4.8 --build-number=62219`. Verify package, signing identity, version, size and checksum before distributing a signed build. Publishing is a separate step.
