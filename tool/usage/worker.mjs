const site = "https://kurojay246.github.io";
const purge = (db) => [
  db.prepare("DELETE FROM monthly_tokens WHERE month < strftime('%Y-%m', 'now')"),
  db.prepare("DELETE FROM build_receipts WHERE month < strftime('%Y-%m', 'now')"),
];
// Recheck UTC at write time so a delayed request cannot reinsert expired tokens.
const register = `
  INSERT INTO monthly_tokens (month, token)
  SELECT ?, ? WHERE ? = strftime('%Y-%m', 'now')
  ON CONFLICT (month, token) DO NOTHING`;
const firstOpen = `
  INSERT INTO build_receipts (month, token, build, kind)
  SELECT ?, ?, ?, ? WHERE ? = strftime('%Y-%m', 'now')
  ON CONFLICT (month, token) DO NOTHING`;
const click = `
  INSERT INTO monthly_usage (month, download_clicks)
  VALUES (strftime('%Y-%m', 'now'), 1)
  ON CONFLICT (month) DO UPDATE SET download_clicks = download_clicks + 1`;

async function readBody(request, size) {
  const length = request.headers.get("content-length");
  if (length !== null && Number(length) !== size) return null;
  if (!request.body) return size === 0 ? "" : null;
  const bytes = new Uint8Array(size);
  let offset = 0;
  for await (const chunk of request.body) {
    if (chunk.length > size - offset) return null;
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  return offset === size ? String.fromCharCode(...bytes) : null;
}

export default {
  async fetch(request, env) {
    const { pathname, search } = new URL(request.url);
    if (search || !["/active", "/installed", "/download"].includes(pathname)) {
      return new Response(null, { status: 404 });
    }
    if (request.method !== "POST") return new Response(null, { status: 405 });
    const download = pathname === "/download";
    if (download && request.headers.get("origin") !== site) {
      return new Response(null, { status: 403 });
    }
    const headers = download ? { "Access-Control-Allow-Origin": site } : {};
    const reply = (status) => new Response(null, { status, headers });
    try {
      let write;
      if (download) {
        if (await readBody(request, 0) !== "") return reply(400);
        write = env.DB.prepare(click);
      } else {
        const type = request.headers.get("content-type") ?? "";
        if (!/^text\/plain(?:\s*;\s*charset=utf-8)?$/i.test(type)) return reply(415);
        const installed = pathname === "/installed";
        const body = await readBody(request, installed ? 48 : 40);
        if (body === null) return reply(400);
        const month = new Date().toISOString().slice(0, 7);
        if (installed) {
          const match = /^(\d{4}-\d{2}):(\d{6})([iu]):([0-9a-f]{32})$/.exec(body);
          if (!match || match[1] !== month || match[2] === "000000") return reply(400);
          const [, , build, kind, token] = match;
          write = env.DB.prepare(firstOpen).bind(month, token, Number(build), kind, month);
        } else {
          if (!/^\d{4}-\d{2}:[0-9a-f]{32}$/.test(body)) return reply(400);
          const [reported, token] = body.split(":");
          if (reported !== month) return reply(400);
          write = env.DB.prepare(register).bind(month, token, month);
        }
      }
      await env.DB.batch([...purge(env.DB), write]);
      return reply(204);
    } catch {
      return reply(503);
    }
  },

  async scheduled(_event, env) {
    await env.DB.batch(purge(env.DB));
  },
};
