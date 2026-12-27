# StudyShift monthly usage

This folder contains an optional Worker and one D1 schema. No public reporting
route, authentication token or external package is required to run the tests.
From the repository root with Node 24, run

    node --test tool/usage/worker.test.mjs

The tests use an in-memory SQLite database, simulated D1 batches and a fixed UTC
clock. They do not contact Cloudflare or test provider quotas, production CORS,
or hosted scheduling.

## Collection

- POST /active accepts exactly 40 ASCII bytes of text/plain (optional UTF-8
  charset). Send the current UTC month as YYYY-MM, a colon and 32 lowercase hex
  digits. Generate a fresh random 16-byte value locally each month and reuse it
  only within that month. Never derive it from a device, account or schedule.
  A new token counts once. Both new and duplicate submissions return 204.
- POST /download accepts a simple empty POST from https://kurojay246.github.io.
  Use no custom headers or credentials. The Worker declines preflights.
  Every accepted click counts separately and returns 204. Do not wait for
  measurement before opening a download.
- A valid submission or daily midnight UTC maintenance removes older tokens.
  The aggregate rows remain. The schema does not store IP addresses, user
  agents, filenames, schedule contents or event timestamps. The Worker emits
  no application logs. Provider request processing and recovery retention are
  separate from application data and must be reviewed before activation.

Counts estimate participating installations and download clicks. Reinstalling
or clearing storage may change a token. Clicks do not prove completed downloads.
Origin checks limit normal browsers to the approved site origin, which includes
other paths on the same host. A non-browser client can forge submissions.
The counters are unsuitable for access control, billing or exact user totals.

## Private reporting

After separate approval and provisioning, use the authenticated Cloudflare D1
console for the dedicated database. Run this read-only query there.

```sql
SELECT month, active_installations, download_clicks
FROM monthly_usage
ORDER BY month DESC;
```

A missing month indicates no recorded events. Avoid exporting token rows.
The Worker has no endpoint to read the totals.

## Configuration reference

The example TOML is inert with a placeholder database ID. The intended setup
uses a dedicated D1 database initialized with schema.sql and bound as DB,
Workers observability disabled, and a daily UTC maintenance trigger. Keep any
real configuration and credentials outside the repository. No paid services
are required by this design. Check available free-tier quotas before use.
Review the [D1 batch contract](https://developers.cloudflare.com/d1/worker-api/d1-database/)
and [Cron Triggers](https://developers.cloudflare.com/workers/configuration/cron-triggers/)
when validating a hosted setup.

## Connecting approved clients

Only after service approval and hosted verification, set STUDYSHIFT_USAGE_ORIGIN
with --dart-define for the personal release build and data-usage-origin on the
site html element to the same HTTPS Worker origin without a trailing slash.
With neither set, the app switch stays hidden and the website sends no clicks.
The website honors Do Not Track and Global Privacy Control. Count both APK
and fallback clicks as clicks, even when one visitor uses both. Test the
published origin and its notice before enabling. This cannot count past users.

## Private owner dashboard

On Windows, run `node tool/usage/dashboard.mjs` with Node 24 and the existing
StudyShift Wrangler login. The default CLI is the user-installed Wrangler
JavaScript entry point. For a project-specific installation set
`STUDYSHIFT_WRANGLER_JS` to the trusted absolute path of its `bin/wrangler.js`.
The command uses the StudyShift Cloudflare configuration and reads only
monthly aggregates. It writes an ignored local snapshot to
`output/StudyShift-dashboard.html`. Regenerate to refresh.

The website and update feed checks represent a single point in time. Missing
data is distinct from zero. Participation is optional and download clicks
can repeat. Neither metric establishes a unique human count. Keep the
generated snapshot private and outside the distributed website.
