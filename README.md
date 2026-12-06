# StudyShift download page

This is the small static download page for the private StudyShift Android app. It contains no account flow, analytics, telemetry, or schedule data. The visible logo uses the approved S symbol and wordmark from `app/assets/branding/`.

## Local preview

Open `index.html` directly or serve this folder with a static HTTP server. The page reads `release.json` when served over HTTP. It does not package or host an APK itself; the download link points to the verified Google Drive file.

## Current release package

`release.json` identifies the signed StudyShift `0.4.1` (version code 62061) universal Android Stable release in a new immutable Drive file. The anonymous Drive download was verified at 66,594,880 bytes with SHA-256 `1094FEC42D82D158B0E82F7FFDDE5133243C2CEF3DEDF76B7E7E38117A2EC821`. Drive access is anyone-with-the-link, viewer. The live page displays the user-facing version only, not the internal version code.

Drive access is separate from website publishing. The APK is shared as anyone-with-the-link, read-only. The manifest uses Drive's direct file-download endpoint so the website and in-app updater receive the APK bytes; that endpoint was verified anonymously against the published size and SHA-256.

The release signing identity must be preserved for in-place Android updates. If Android rejects an update because the signing identity differs, users should keep the existing app and data until a StudyShift backup is verified.

## Publishing

The site is published from the `gh-pages` branch. After the site text and verified release entry are committed on `main`, run `tool/publish-download-site.ps1`. This publishes the site files only; it does not upload an APK or modify Drive access.

Do not commit APKs, signing material, personal schedules, imports, or runtime screenshots to Git.
