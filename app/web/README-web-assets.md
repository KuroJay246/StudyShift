# Flutter Web preview assets

The SQLite WebAssembly and Drift worker assets are pinned to the same Drift release as `pubspec.lock` (`drift` 2.35.3).

Source: [Drift 2.35.3 release](https://github.com/simolus3/drift/releases/tag/drift-2.35.3)

| File | SHA-256 |
| --- | --- |
| `sqlite3.wasm` | `EFD308BE92A34F3AA15F289A37F213B0230FD80888A1364326EE29579D892D37` |
| `drift_worker.js` | `A54B81412D4C4AB56653BB9E4C02912B0820BB37E2BBA00722DDEF4D78083D4A` |

The browser favicon is the dedicated `studyshift-favicon.svg` copied byte-for-byte from `distribution-site/assets/studyshift-favicon.svg`. Installable-app icons use the approved square PNG from `distribution-site/assets/studyshift-icon-512.png`; 192px versions are resized from that square source with aspect ratio preserved.
