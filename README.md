# StudyShift private download page

This static page has no account flow, analytics, telemetry, or schedule data. It links to the signed Android package stored in Google Drive.

## Website

The download page is published from the `gh-pages` branch. The checked-in
source remains `distribution-site/` on `main`; after a release is verified,
run `tool/publish-download-site.ps1` to copy only that folder's tracked files
to the Pages branch. The APK is not included in the website; the page links to
the current Drive release.

## Local preview

Open `index.html` directly or serve this folder with a static HTTP server. The primary download button opens the Drive file. The matching universal APK copy is in `downloads/` for local review.

## Current Drive package

The current signed universal Android release is `StudyShift-0.1.0-build-34512.apk` (59,299,178 bytes). Its SHA-256 is recorded in `release.json`. It is stored in the private Google Drive folder **StudyShift Releases**. The Drive file remains owner-only; add a specific recipient in Drive before sharing it with a friend.

This signing identity was created locally on the owner's Windows account. Keep the keystore and its Windows-user-protected password file together and preserve them for every future update. Losing that identity means Android will reject updates signed with a replacement key.

This signed release identity cannot update an installation signed with a different key. Anyone with important local data in a differently signed build should export and verify a StudyShift backup first. Remove the old installation only after that backup is confirmed, then install the signed build and restore. Do not uninstall an existing installation until its backup is verified.

## Privacy and release boundary

The website contains no schedule data, account flow, analytics, or telemetry.
The Drive APK remains governed by its own sharing permissions; publishing the
page does not make that file public. Do not commit APKs, signing material,
personal schedules, imports, or runtime screenshots to Git.
