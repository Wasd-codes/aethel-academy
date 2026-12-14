"use strict";
const http = require("node:http"), fs = require("node:fs"), path = require("node:path"), crypto = require("node:crypto"), zlib = require("node:zlib");
const { Pool } = require("pg");

const PORT = Number(process.env.PORT || 3000), COOKIE = "aethel_sid";
const read = (p) => fs.readFileSync(path.join(__dirname, p));
const INDEX_HTML = read("index.html"), INDEX_GZ = zlib.gzipSync(INDEX_HTML);
const SEC = { "X-Content-Type-Options": "nosniff", "Referrer-Policy": "strict-origin-when-cross-origin" };
const STATIC = {
  "/manifest.json": ["application/manifest+json; charset=utf-8", "public, max-age=3600", read("public/manifest.json")],
  "/sw.js": ["application/javascript; charset=utf-8", "no-cache", read("public/sw.js")],
  "/apple-touch-icon.png": ["image/png", "public, max-age=86400", read("public/apple-touch-icon.png")],
  "/icon-512.png": ["image/png", "public, max-age=86400", read("public/icon-512.png")],
};

const hashPw = (pw, salt = crypto.randomBytes(16).toString("hex")) => `${salt}:${crypto.scryptSync(pw, salt, 64).toString("hex")}`;
const checkPw = (pw, stored) => {
  const [salt, hex] = String(stored || "").split(":");
  return !!(salt && hex && crypto.timingSafeEqual(Buffer.from(hex, "hex"), crypto.scryptSync(pw, salt, 64)));
};
const parseCookies = (hdr = "") => Object.fromEntries(hdr.split(";").map((c) => c.trim().split("=")).filter(([k]) => k).map(([k, ...v]) => [k, decodeURIComponent(v.join("="))]));
const cookieHdr = (val, maxAge) => `${COOKIE}=${encodeURIComponent(val)}; HttpOnly; SameSite=Lax; Path=/; Max-Age=${maxAge}${process.env.RENDER === "true" ? "; Secure" : ""}`;
const sendJson = (res, code, data, extra = {}) => {
  res.writeHead(code, { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", ...SEC, ...extra });
  res.end(JSON.stringify(data));
};
const readJson = (req) => new Promise((resolve, reject) => {
  let body = "";
  req.on("error", reject);
  req.on("data", (c) => { body += c; if (body.length > 2_000_000) { req.destroy(); reject(new Error("Payload too large")); } });
  req.on("end", () => { try { resolve(body ? JSON.parse(body) : {}); } catch { resolve({}); } });
});

async function initDb() {
  const ddl = [
    `CREATE TABLE IF NOT EXISTS users (email TEXT PRIMARY KEY, password_hash TEXT NOT NULL, state_json TEXT NOT NULL, updated_at TEXT NOT NULL)`,
    `CREATE TABLE IF NOT EXISTS sessions (token TEXT PRIMARY KEY, email TEXT NOT NULL REFERENCES users(email) ON DELETE CASCADE, expires_at TEXT NOT NULL)`,
  ];
  const url = (process.env.DATABASE_URL || "").trim();
  if (url) {
    const ssl = !url.includes("localhost") && !url.includes("127.0.0.1") ? { rejectUnauthorized: false } : false;
    const pool = new Pool({ connectionString: url, ssl });
    for (let i = 1; i <= 10; i++) {
      try { for (const q of ddl) await pool.query(q); break; }
      catch (err) { if (i === 10) throw err; await new Promise((r) => setTimeout(r, 2000)); }
    }
    const pg = (s) => { let i = 0; return s.replace(/\?/g, () => `$${++i}`); };
    return { driver: "postgres", get: async (s, p = []) => (await pool.query(pg(s), p)).rows[0], run: async (s, p = []) => { await pool.query(pg(s), p); }, close: () => pool.end() };
  }
  const { DatabaseSync } = require("node:sqlite");
  const dir = process.env.DATA_DIR || path.join(__dirname, "data");
  fs.mkdirSync(dir, { recursive: true });
  const sq = new DatabaseSync(path.join(dir, "aethel.db"));
  sq.exec("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;");
  ddl.forEach((q) => sq.exec(q));
  return { driver: "sqlite", get: async (s, p = []) => sq.prepare(s).get(...p), run: async (s, p = []) => { sq.prepare(s).run(...p); }, close: () => sq.close() };
}

initDb().then((db) => {
  const prune = () => db.run("DELETE FROM sessions WHERE expires_at <= ?", [new Date().toISOString()]).catch(() => {});
  prune();
  const pruneTimer = setInterval(prune, 6 * 3600_000);
  pruneTimer.unref();

  const authEmail = async (req) => {
    const sid = parseCookies(req.headers.cookie)[COOKIE];
    if (!sid) return null;
    const row = await db.get("SELECT email FROM sessions WHERE token = ? AND expires_at > ?", [sid, new Date().toISOString()]);
    return row ? row.email : null;
  };
  const issueSession = async (email, state) => {
    const sid = crypto.randomBytes(32).toString("hex");
    await db.run("INSERT INTO sessions (token, email, expires_at) VALUES (?, ?, ?)", [sid, email, new Date(Date.now() + 30 * 86400_000).toISOString()]);
    return [{ ok: true, state }, { "Set-Cookie": cookieHdr(sid, 30 * 86400) }];
  };

  const server = http.createServer(async (req, res) => {
    const urlPath = (req.url || "/").split("?")[0], m = req.method;
    try {
      if (m === "GET" && STATIC[urlPath]) {
        const [ct, cc, buf] = STATIC[urlPath];
        res.writeHead(200, { "Content-Type": ct, "Cache-Control": cc, ...SEC });
        return res.end(buf);
      }
      if (m === "GET" && urlPath === "/api/health") return sendJson(res, 200, { ok: true, storage: db.driver, uptimeSec: Math.round(process.uptime()) });
      if (m === "POST" && urlPath === "/api/signup") {
        const { email, password, state } = await readJson(req), norm = String(email || "").trim().toLowerCase();
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(norm) || !password || String(password).length < 6 || !state || typeof state !== "object") return sendJson(res, 400, { error: "Valid email and password (6+ chars) required." });
        if (await db.get("SELECT email FROM users WHERE email = ?", [norm])) return sendJson(res, 409, { error: "An account with that email already exists. Please log in." });
        await db.run("INSERT INTO users (email, password_hash, state_json, updated_at) VALUES (?, ?, ?, ?)", [norm, hashPw(String(password)), JSON.stringify(state), new Date().toISOString()]);
        const [body, hdrs] = await issueSession(norm, state);
        return sendJson(res, 200, body, hdrs);
      }
      if (m === "POST" && urlPath === "/api/login") {
        const { email, password } = await readJson(req), norm = String(email || "").trim().toLowerCase();
        const user = await db.get("SELECT email, password_hash, state_json FROM users WHERE email = ?", [norm]);
        if (!user || !checkPw(String(password || ""), user.password_hash)) return sendJson(res, 401, { error: "Invalid email or password." });
        const [body, hdrs] = await issueSession(norm, JSON.parse(user.state_json));
        return sendJson(res, 200, body, hdrs);
      }
      if (m === "POST" && urlPath === "/api/logout") {
        const sid = parseCookies(req.headers.cookie)[COOKIE];
        if (sid) await db.run("DELETE FROM sessions WHERE token = ?", [sid]);
        return sendJson(res, 200, { ok: true }, { "Set-Cookie": cookieHdr("", 0) });
      }
      if (m === "GET" && urlPath === "/api/state") {
        const email = await authEmail(req);
        if (!email) return sendJson(res, 200, { authenticated: false, state: null });
        const row = await db.get("SELECT state_json FROM users WHERE email = ?", [email]);
        return sendJson(res, 200, { authenticated: !!row, state: row ? JSON.parse(row.state_json) : null });
      }
      if (m === "PUT" && urlPath === "/api/state") {
        const email = await authEmail(req);
        if (!email) return sendJson(res, 401, { error: "Authentication required." });
        const { state } = await readJson(req);
        if (!state || typeof state !== "object") return sendJson(res, 400, { error: "Missing state." });
        await db.run("UPDATE users SET state_json = ?, updated_at = ? WHERE email = ?", [JSON.stringify(state), new Date().toISOString(), email]);
        return sendJson(res, 200, { ok: true });
      }
      if (m === "GET" && urlPath === "/api/export") {
        const email = await authEmail(req);
        if (!email) return sendJson(res, 401, { error: "Authentication required." });
        const row = await db.get("SELECT state_json, updated_at FROM users WHERE email = ?", [email]);
        if (!row) return sendJson(res, 404, { error: "Account not found." });
        res.writeHead(200, { "Content-Type": "application/json; charset=utf-8", "Content-Disposition": `attachment; filename="aethel-backup-${new Date().toISOString().slice(0, 10)}.json"`, "Cache-Control": "no-store", ...SEC });
        return res.end(JSON.stringify({ exportedAt: new Date().toISOString(), updatedAt: row.updated_at, state: JSON.parse(row.state_json) }, null, 2));
      }
      if (m === "POST" && urlPath === "/api/import") {
        const email = await authEmail(req);
        if (!email) return sendJson(res, 401, { error: "Authentication required." });
        const payload = await readJson(req), imported = payload.state || payload;
        if (!imported || typeof imported !== "object" || !imported.user) return sendJson(res, 400, { error: "Invalid backup file format." });
        imported.user.email = email;
        await db.run("UPDATE users SET state_json = ?, updated_at = ? WHERE email = ?", [JSON.stringify(imported), new Date().toISOString(), email]);
        return sendJson(res, 200, { ok: true, state: imported });
      }
      if (m === "POST" && urlPath === "/api/coach") {
        const { message, mode, context, history = [] } = await readJson(req);
        const sys = `You are Aethel Academy's concise Socratic AI Study Coach for ${context || "high school / college"} (mode: ${mode || "standard"}). Teach clearly step by step, never give personal medical advice, keep replies under 120 words.`;
        const gKey = (process.env.GEMINI_API_KEY || "").trim(), oKey = (process.env.OPENAI_API_KEY || "").trim();
        if (gKey) {
          const contents = [...history.slice(-6).map((x) => ({ role: x.r === "u" ? "user" : "model", parts: [{ text: x.t }] })), { role: "user", parts: [{ text: String(message || "") }] }];
          const r = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=${encodeURIComponent(gKey)}`, {
            method: "POST", headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ systemInstruction: { parts: [{ text: sys }] }, contents }),
          });
          const d = await r.json();
          const reply = d?.candidates?.[0]?.content?.parts?.[0]?.text;
          if (reply) return sendJson(res, 200, { reply });
        } else if (oKey) {
          const messages = [{ role: "system", content: sys }, ...history.slice(-6).map((x) => ({ role: x.r === "u" ? "user" : "assistant", content: x.t })), { role: "user", content: String(message || "") }];
          const r = await fetch("https://api.openai.com/v1/chat/completions", {
            method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${oKey}` },
            body: JSON.stringify({ model: "gpt-4o-mini", messages, max_tokens: 260 }),
          });
          const d = await r.json();
          const reply = d?.choices?.[0]?.message?.content;
          if (reply) return sendJson(res, 200, { reply });
        }
        return sendJson(res, 200, { fallback: true });
      }
      const gz = (req.headers["accept-encoding"] || "").includes("gzip");
      res.writeHead(200, { "Content-Type": "text/html; charset=utf-8", Vary: "Accept-Encoding", ...SEC, ...(gz ? { "Content-Encoding": "gzip" } : {}) });
      res.end(gz ? INDEX_GZ : INDEX_HTML);
    } catch { sendJson(res, 500, { error: "Server error" }); }
  });

  server.listen(PORT, "0.0.0.0", () => console.log(`Aethel Academy listening on http://0.0.0.0:${PORT} (${db.driver})`));
  const shutdown = () => { clearInterval(pruneTimer); server.close(async () => { try { await db.close(); } catch {} process.exit(0); }); };
  process.on("SIGTERM", shutdown); process.on("SIGINT", shutdown);
});
