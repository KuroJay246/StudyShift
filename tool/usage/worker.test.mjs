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
  return { sql, send, active, download, totals, tokens, scheduled };
}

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
