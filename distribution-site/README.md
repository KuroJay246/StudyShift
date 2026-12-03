# StudyShift download page

This is the small static download page for the private StudyShift Android app. It contains no account flow, analytics, telemetry, or schedule data. The visible logo uses the approved S symbol and wordmark from `app/assets/branding/`.

## Local preview

Open `index.html` directly or serve this folder with a static HTTP server. The page reads `release.json` when served over HTTP. It does not package or host an APK itself; the download link points to the verified Google Drive file.

## Current release package

`release.json` identifies the signed `0.3.1` ARM64 package. Its SHA-256, package identity, version, signing certificate, manifest restrictions, install, and Galaxy in-place update were checked before publishing this page update. The file is in the existing StudyShift Releases Drive folder. Do not display internal build codes on the public page.

Drive access is separate from website publishing. The current APK is shared as anyone-with-the-link, read-only. The page itself is publicly accessible. StudyShift does not require an account; Google Drive may still show its standard download confirmation for APK files.

The release signing identity must be preserved for in-place Android updates. If Android rejects an update because the signing identity differs, users should keep the existing app and data until a StudyShift backup is verified.

## Publishing

The site is published from the `gh-pages` branch. Once the site text and a verified release entry are committed on `main`, run `tool/publish-download-site.ps1`. This publishes the site files only; it does not upload an APK, modify Drive access, or approve a release.

Do not commit APKs, signing material, personal schedules, imports, or runtime screenshots to Git.
