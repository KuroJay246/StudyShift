import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import test from "node:test";
import worker from "./worker.mjs";

const site = "https://kurojay246.github.io";
const month = "2027-01";
const token = "ab".repeat(16);
const schema = readFileSync(new URL("./schema.sql", import.meta.url), "utf8");

function fixture(t) {
  t.mock.timers.enable({ apis: ["Date"], now: Date.parse("2027-01-01T00:00:01Z") });
  const sql = new DatabaseSync(":memory:");
  t.after(() => sql.close());
  sql.function("strftime", (format, instant) => {
    assert.equal(format, "%Y-%m");
    assert.equal(instant, "now");
    return new Date().toISOString().slice(0, 7);
  });
  sql.exec(schema);
  sql.exec(schema);
  const DB = {
    prepare(query) {
      const statement = sql.prepare(query);
      const bind = (...values) => ({ run: () => statement.run(...values) });
      return { bind, ...bind() };
    },
    batch(statements) {
      sql.exec("BEGIN");
      try {
        for (const statement of statements) statement.run();
        sql.exec("COMMIT");
      } catch (error) {
        sql.exec("ROLLBACK");
        throw error;
      }
    },
  };
  const send = (path, options) =>
    worker.fetch(new Request("https://example.invalid" + path, {
      method: "POST", ...options,
    }), { DB });
  const active = (body = month + ":" + token, type = "text/plain") =>
    send("/active", { body, headers: { "Content-Type": type } });
  const download = (origin = site, body) =>
    send("/download", { body, headers: { Origin: origin } });
  const rows = (query) => sql.prepare(query).all().map((row) => Object.values(row));
  const totals = () => rows("SELECT * FROM monthly_usage ORDER BY month");
  const tokens = () => rows("SELECT * FROM monthly_tokens ORDER BY month, token");
  const scheduled = () => worker.scheduled({}, { DB });
  const installed = (body = month + ":062243i:" + token, type = "text/plain") =>
    send("/installed", { body, headers: { "Content-Type": type } });
  const builds = () => rows("SELECT * FROM build_usage ORDER BY month, build");
  const receipts = () => rows("SELECT month, token FROM build_receipts ORDER BY month, token");
  return { sql, send, active, download, totals, tokens, scheduled, installed, builds, receipts };
}

test("first opens count once per receipt, separately by build and kind", async (t) => {
  const { installed, builds, receipts, totals } = fixture(t);
  for (const response of await Promise.all([installed(), installed(), installed()])) {
    assert.equal(response.status, 204);
    assert.equal(response.body, null);
  }
  const upgrade = month + ":062243u:" + "cd".repeat(16);
  assert.equal((await installed(upgrade, "text/plain;charset=UTF-8")).status, 204);
  assert.equal((await installed(upgrade)).status, 204);
  assert.equal((await installed(month + ":000001i:" + "01".repeat(16))).status, 204);
  assert.deepEqual(builds(), [[month, 1, 1, 0], [month, 62243, 1, 1]]);
  assert.equal(receipts().length, 3);
  assert.deepEqual(totals(), []);
});

test("first opens require exactly 48 ASCII bytes and a valid current report", async (t) => {
  const { installed, send, builds, receipts } = fixture(t);
  for (const prefix of [
    "2026-12:062243i:", "2027-02:062243i:", month + ":000000i:",
    month + ":62243u:", month + ":062243x:", month + ":062243I:", month + ":062243:i:",
  ]) assert.equal((await installed(prefix + token)).status, 400);
  for (const invalid of [token.toUpperCase(), token + "\n", token.slice(1), "é".repeat(16)]) {
    assert.equal((await installed(month + ":062243i:" + invalid)).status, 400);
  }
  assert.equal((await installed(undefined, "application/json")).status, 415);
  assert.equal((await send("/installed", { method: "GET" })).status, 405);
  assert.equal((await send("/installed?build=1")).status, 404);
  assert.deepEqual(builds(), []);
  assert.deepEqual(receipts(), []);
});

test("first-open receipts expire at rollover while build totals survive", async (t) => {
  const { installed, scheduled, download, builds, receipts } = fixture(t);
  await installed();
  await scheduled();
  assert.deepEqual(receipts(), [[month, token]]);
  t.mock.timers.setTime(Date.parse("2027-02-01T00:00:00Z"));
  await scheduled();
  assert.deepEqual(receipts(), []);
  await installed("2027-02:062244u:" + "ff".repeat(16));
  t.mock.timers.setTime(Date.parse("2027-03-01T00:00:00Z"));
  await download();
  assert.deepEqual(receipts(), []);
  assert.deepEqual(builds(), [[month, 62243, 1, 0], ["2027-02", 62244, 0, 1]]);
});

test("build counter failure rolls back the receipt for retry", async (t) => {
  const { sql, installed, builds, receipts } = fixture(t);
  sql.exec("CREATE TRIGGER fail BEFORE INSERT ON build_usage BEGIN SELECT RAISE(ABORT, 'fixture'); END");
  assert.equal((await installed()).status, 503);
  assert.deepEqual(receipts(), []);
  sql.exec("DROP TRIGGER fail");
  assert.equal((await installed()).status, 204);
  assert.deepEqual(builds(), [[month, 62243, 1, 0]]);
});

test("monthly registration is idempotent, including concurrent retries", async (t) => {
  const { active, totals, tokens } = fixture(t);
  const responses = await Promise.all([active(), active(), active()]);
  for (const response of responses) {
    assert.equal(response.status, 204);
    assert.equal(response.body, null);
  }
  assert.equal((await active(month + ":" + "0".repeat(32), "text/plain;charset=UTF-8")).status, 204);
  assert.deepEqual(totals(), [[month, 2, 0]]);
  assert.equal(tokens().length, 2);
});

test("simple visitor clicks count separately with only the approved origin", async (t) => {
  const { download, send, totals } = fixture(t);
  for (const origin of [site + ".invalid", "null", "http://kurojay246.github.io"]) {
    assert.equal((await download(origin)).status, 403);
  }
  assert.equal((await send("/download")).status, 403);
  assert.equal((await download(site, "x")).status, 400);
  assert.equal((await send("/download", { method: "OPTIONS" })).status, 405);
  const ok = await download();
  assert.equal(ok.status, 204);
  assert.equal(ok.headers.get("access-control-allow-origin"), site);
  assert.equal((await download()).status, 204);
  assert.deepEqual(totals(), [[month, 0, 2]]);
});

test("reject malformed, stale and oversized reports and expose no public reads", async (t) => {
  const { active, send, totals, tokens } = fixture(t);
  for (const value of [
    "", "2026-12:" + token, "2027-02:" + token, month + ":" + token.toUpperCase(),
    month + ":" + token.slice(1), month + ":" + token + "\n", "x".repeat(65536),
  ]) assert.equal((await active(value)).status, 400);
  assert.equal((await active(undefined, "application/json")).status, 415);
  assert.equal((await send("/active", { method: "GET" })).status, 405);
  assert.equal((await send("/results")).status, 404);
  assert.equal((await send("/active?token=bad")).status, 404);
  assert.deepEqual(totals(), []);
  assert.deepEqual(tokens(), []);
});

test("UTC rollover on click, registration and scheduled purge preserves totals", async (t) => {
  const { active, download, scheduled, totals, tokens } = fixture(t);
  await active();
  await scheduled();
  assert.equal(tokens().length, 1);
  t.mock.timers.setTime(Date.parse("2027-02-01T00:00:00Z"));
  await download();
  assert.deepEqual(tokens(), []);
  await active("2027-02:" + token);
  t.mock.timers.setTime(Date.parse("2027-03-01T00:00:00Z"));
  await active("2027-03:" + token);
  assert.deepEqual(tokens(), [["2027-03", token]]);
  t.mock.timers.setTime(Date.parse("2027-04-01T00:00:00Z"));
  await scheduled();
  assert.deepEqual(tokens(), []);
  assert.deepEqual(totals(), [[month, 1, 0], ["2027-02", 1, 1], ["2027-03", 1, 0]]);
});

test("failed counter writes roll back token insertion and permit retry", async (t) => {
  const { sql, active, tokens, totals } = fixture(t);
  sql.exec("CREATE TRIGGER fail BEFORE INSERT ON monthly_usage BEGIN SELECT RAISE(ABORT, 'fixture'); END");
  assert.equal((await active()).status, 503);
  assert.deepEqual(tokens(), []);
  sql.exec("DROP TRIGGER fail");
  assert.equal((await active()).status, 204);
  assert.deepEqual(totals(), [[month, 1, 0]]);
});
