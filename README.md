# StudyShift

StudyShift is an offline-first Android planner for work, study and personal schedules. Import a roster, review changes before saving, track time worked and see upcoming commitments in home-screen widgets.

[Download StudyShift for Android](https://kurojay246.github.io/StudyShift/) · [Release information](https://kurojay246.github.io/StudyShift/release.json)

## Smart Import

Open Smart Import and choose the original file. StudyShift reads spreadsheet cells and positioned PDF text locally. When the document also needs visual checks, the Android reader supplies scan evidence. Printed roster rows establish the layout where available. A blank cell stays blank. Conflicting codes, names and markings require review.

After selecting your row, expand **Preview your row** to compare dates and readings. Tap a cell to inspect its sources. Supported PDFs can show an outlined page preview while the original document is open. The draft retains review evidence, not the PDF file. **Review PDF coworkers** verifies individual matches for a date without confirming that person's entire schedule. **Compare with scan** keeps extra scan text separate from printed duties.

For a weekly CSV or XLSX timetable, include `term_start`, `term_end`, and `time_zone` on each row. Use a `Time` column with weekday headings, or a `Day` column with headings such as `17:10-19:00`. Keep empty cells in place. Review any missing term details in the source before trying again.

When a scan obscures the date headers, check the recovered PDF dates before choosing a row. If a dense file exceeds the visual layout limit even after compact encoding, the reader can offer a positioned text table for manual review. Check any colour markings against the original before selecting entries.

Check dates, time zone and any flagged entries before saving. Roster intervals describe planned work. They do not establish actual work, staffing requirements or payroll approval.

## Development

- [Flutter application](app/README.md) includes the Android integrations and synthetic tests.
- [Distribution site](distribution-site/) serves the download page and the release manifest used by the in-app updater.
- [Design tokens](docs/design-tokens.json) define shared visual values.

The download page identifies the latest published version. Development changes on main may be ahead of that release. Keep signing keys, device logs, backups and personal rosters out of version control.
