# StudyShift download page

This is the small static download page for the private StudyShift Android app. It counts download clicks without cookies and does not collect schedule data. The visible logo uses the approved S symbol and wordmark from `app/assets/branding/`.

## Local preview

Open `index.html` directly or serve this folder with a static HTTP server. The page reads `release.json` when served over HTTP. It does not package or host an APK itself; the download link points to the verified Google Drive file.

## Current release package

`release.json` identifies the signed StudyShift `0.4.24` (version code 62274) universal Android Stable release in an immutable Drive file. The anonymous Drive download was verified at 57,826,236 bytes with SHA-256 `B49CA9097701960BBC1D9FADE6F9E47FFB22DC579F2E5EEDFA2B54BA259BB772`. Drive access is anyone-with-the-link, viewer. The live page displays the user-facing version only, not the internal version code.

Drive access is separate from website publishing. The APK is shared as anyone-with-the-link, read-only. The manifest uses Drive's direct file-download endpoint so the website and in-app updater receive the APK bytes; that endpoint was verified anonymously against the published size and SHA-256.

The release signing identity must be preserved for in-place Android updates. If Android rejects an update because the signing identity differs, users should keep the existing app and data until a StudyShift backup is verified.

## Publishing

The site is published from the `gh-pages` branch. Before committing a new release entry, run `tool/verify-release-download.ps1 -ManifestPath distribution-site/release.json` from the repository root. It anonymously streams the APK and checks its ZIP signature, byte count and SHA-256 against the manifest. After the site text and verified release entry are committed on `main`, run `tool/publish-download-site.ps1`. This publishes the site files only; it does not upload an APK or modify Drive access.

Do not commit APKs, signing material, personal schedules, imports, or runtime screenshots to Git.
