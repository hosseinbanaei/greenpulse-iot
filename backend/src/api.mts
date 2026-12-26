// HTTP API, server-sent events and static hosting of the web build.
import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { extname, join, resolve, sep } from "node:path";
import { pipeline } from "node:stream";
import type { DatabaseSync } from "node:sqlite";
import { createGzip } from "node:zlib";
import { createSession, hashPassword, rateLimiter, sessionUser, sha256, verifyPassword } from "./auth.mts";
import { claimDevice, releaseDevice } from "./devices.mts";
import type { Hub } from "./hub.mts";
import { ACTUATORS, SENSORS, TOPIC_ROOT, type Actuator, type Sensor } from "./protocol.mts";

export interface ApiOptions {
  db: DatabaseSync;
  hub: Hub;
  publish: (topic: string, payload: string, retain: boolean) => void;
  allowSignup: boolean;
  corsOrigin?: string;
  webRoot?: string;
}

class HttpError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

const fail = (status: number, message: string): never => {
  throw new HttpError(status, message);
};

async function readBody(req: IncomingMessage): Promise<Record<string, unknown>> {
  let size = 0;
  const chunks: Buffer[] = [];
  for await (const chunk of req) {
    size += (chunk as Buffer).length;
    if (size > 8192) fail(413, "Request body too large.");
    chunks.push(chunk as Buffer);
  }
  try {
    const body = JSON.parse(Buffer.concat(chunks).toString() || "{}");
    if (typeof body === "object" && body !== null && !Array.isArray(body)) return body;
  } catch {
    // reported below
  }
  return fail(400, "Expected a JSON object.");
}

const str = (v: unknown, name: string, min = 1, max = 80): string =>
  typeof v === "string" && v.trim().length >= min && v.length <= max ? v.trim() : fail(400, `Invalid ${name}.`);
const num = (v: unknown, name: string, min: number, max: number): number =>
  typeof v === "number" && Number.isFinite(v) && v >= min && v <= max ? v : fail(400, `Invalid ${name} (${min} to ${max}).`);
const oneOf = <T extends string>(v: unknown, allowed: readonly T[], name: string): T =>
  allowed.includes(v as T) ? (v as T) : fail(400, `Invalid ${name}.`);

function ruleFrom(body: Record<string, unknown>) {
  const actuator = body.actuator == null ? null : oneOf(body.actuator, ACTUATORS, "actuator");
  return [
    str(body.name, "name"),
    oneOf(body.sensor, SENSORS, "sensor"),
    oneOf(body.op, ["above", "below"] as const, "op"),
    num(body.threshold, "threshold", -20, 100),
    num(body.hysteresis, "hysteresis", 0, 50),
    actuator,
    actuator ? num(body.runSeconds, "runSeconds", 1, actuator === "pump" ? 60 : 1800) : 0,
    body.enabled === false ? 0 : 1,
  ] as const;
}

const RULE_COLUMNS = "id, name, sensor, op, threshold, hysteresis, actuator, run_s AS runSeconds, enabled, active";

const MIME: Record<string, string> = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript",
  ".mjs": "text/javascript",
  ".css": "text/css",
  ".json": "application/json",
  ".png": "image/png",
  ".ico": "image/x-icon",
  ".wasm": "application/wasm",
  ".otf": "font/otf",
  ".ttf": "font/ttf",
};
// Images are compressed already.
const COMPRESSIBLE = new Set([".html", ".js", ".mjs", ".css", ".json", ".wasm", ".otf", ".ttf"]);

export function createApi(options: ApiOptions) {
  const { db, hub, publish } = options;
  const streams = new Map<number, Set<ServerResponse>>();
  const loginLimit = rateLimiter(10, 60_000);
  const claimLimit = rateLimiter(10, 60_000);

  function emit(ownerId: number, event: string, data: unknown) {
    for (const res of streams.get(ownerId) ?? []) res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
  }

  async function route(req: IncomingMessage, res: ServerResponse, path: string, query: URLSearchParams): Promise<[number, unknown] | null> {
    const method = req.method ?? "GET";
    const key = `${method} ${path}`;
    const ip = req.socket.remoteAddress ?? "";

    if (key === "GET /api/health") return [200, { ok: true }];
    if (key === "POST /api/auth/register" || key === "POST /api/auth/login") {
      const body = await readBody(req);
      const email = str(body.email, "email", 3, 254).toLowerCase();
      const password = str(body.password, "password", 10, 200);
      if (!loginLimit(`${ip} ${email}`)) fail(429, "Too many attempts. Try again in a minute.");
      let user = db.prepare("SELECT id, password_hash FROM users WHERE email = ?").get(email) as
        | { id: number; password_hash: string }
        | undefined;
      if (path.endsWith("register")) {
        if (!options.allowSignup) fail(403, "Sign-up is disabled on this server.");
        if (!email.includes("@")) fail(400, "Invalid email.");
        if (user) fail(409, "That email is already registered.");
        const { lastInsertRowid } = db
          .prepare("INSERT INTO users (email, password_hash, created_at) VALUES (?, ?, ?)")
          .run(email, hashPassword(password), Date.now());
        return [201, { token: createSession(db, Number(lastInsertRowid)) }];
      }
      if (!user || !verifyPassword(password, user.password_hash)) fail(401, "Wrong email or password.");
      return [200, { token: createSession(db, user!.id) }];
    }

    const token = req.headers.authorization?.replace(/^Bearer /, "") ?? "";
    const userId = sessionUser(db, token) ?? fail(401, "Sign in required.");

    if (key === "POST /api/auth/logout") {
      db.prepare("DELETE FROM sessions WHERE token_hash = ?").run(sha256(token));
      return [200, {}];
    }
    if (key === "GET /api/events") {
      res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-store", "x-accel-buffering": "no" });
      res.write(": connected\n\n");
      const set = streams.get(userId) ?? new Set();
      streams.set(userId, set.add(res));
      const ping = setInterval(() => res.write(": ping\n\n"), 15_000);
      res.on("close", () => {
        clearInterval(ping);
        set.delete(res);
      });
      return null;
    }
    if (key === "GET /api/devices") {
      const rows = db.prepare("SELECT id FROM devices WHERE owner_id = ? ORDER BY name").all(userId) as { id: string }[];
      return [200, rows.map((r) => hub.snapshot(r.id))];
    }
    if (key === "POST /api/devices/claim") {
      const body = await readBody(req);
      if (!claimLimit(`${ip} ${userId}`)) fail(429, "Too many attempts. Try again in a minute.");
      const id = str(body.deviceId, "deviceId", 2, 32);
      if (!claimDevice(db, userId, id, str(body.code, "code"), str(body.name, "name"))) {
        fail(404, "Unknown device id or claim code, or the device already has an owner.");
      }
      return [201, hub.snapshot(id)];
    }
    if (key === "GET /api/alerts") {
      return [200, db.prepare(
        `SELECT a.id, a.device_id AS deviceId, d.name AS deviceName, a.severity, a.message,
                a.opened_at AS openedAt, a.resolved_at AS resolvedAt, a.read_at AS readAt
         FROM alerts a JOIN devices d ON d.id = a.device_id WHERE d.owner_id = ? ORDER BY a.opened_at DESC LIMIT 100`,
      ).all(userId)];
    }
    if (key === "POST /api/alerts/read") {
      db.prepare("UPDATE alerts SET read_at = ? WHERE read_at IS NULL AND device_id IN (SELECT id FROM devices WHERE owner_id = ?)")
        .run(Date.now(), userId);
      return [200, {}];
    }

    const match = /^\/api\/devices\/([a-z0-9-]{2,32})(?:\/(\w+)(?:\/(\w+))?)?$/.exec(path);
    if (!match) return fail(404, "Not found.");
    const [, id, section, item] = match as unknown as [string, string, string | undefined, string | undefined];
    // The same answer for "absent" and "not yours" avoids revealing device ids.
    const device = hub.device(id);
    if (!device || device.owner_id !== userId) fail(404, "Device not found.");
    const action = `${method} ${section ?? ""}`;

    if (action === "GET ") return [200, hub.snapshot(id)];
    if (action === "PATCH ") {
      const body = await readBody(req);
      if (body.name !== undefined) db.prepare("UPDATE devices SET name = ? WHERE id = ?").run(str(body.name, "name"), id);
      if (body.sampleMs !== undefined) {
        const sampleMs = Math.round(num(body.sampleMs, "sampleMs", 1000, 600_000));
        db.prepare("UPDATE devices SET sample_ms = ? WHERE id = ?").run(sampleMs, id);
        publish(`${TOPIC_ROOT}/${id}/config`, JSON.stringify({ sampleMs }), true);
      }
      hub.changed(id);
      return [200, hub.snapshot(id)];
    }
    if (action === "DELETE ") {
      releaseDevice(db, id);
      return [200, {}];
    }
    if (action === "GET history") {
      const sensor = oneOf(query.get("sensor"), SENSORS, "sensor") as Sensor;
      const hours = num(Number(query.get("hours") ?? 24), "hours", 1, 24 * 30);
      const bucket = Math.ceil((hours * 3600_000) / 180);
      return [200, db.prepare(
        `SELECT (ts / ?) * ? AS ts, ROUND(AVG(value), 2) AS avg, MIN(value) AS min, MAX(value) AS max
         FROM readings WHERE device_id = ? AND sensor = ? AND ts > ? GROUP BY ts / ? ORDER BY ts`,
      ).all(bucket, bucket, id, sensor, Date.now() - hours * 3600_000, bucket)];
    }
    if (action === "GET commands") {
      return [200, db.prepare(
        `SELECT id, actuator, turn_on AS turnOn, source, status, reason, created_at AS createdAt
         FROM commands WHERE device_id = ? ORDER BY created_at DESC LIMIT 30`,
      ).all(id)];
    }
    if (action === "POST commands") {
      const body = await readBody(req);
      const actuator = oneOf(body.actuator, ACTUATORS, "actuator") as Actuator;
      if (typeof body.on !== "boolean") fail(400, "Invalid on.");
      const duration = body.durationS == null ? undefined : Math.round(num(body.durationS, "durationS", 1, actuator === "pump" ? 60 : 1800));
      const result = hub.sendCommand(id, actuator, body.on as boolean, "manual", duration);
      if ("error" in result) fail(409, result.error === "offline" ? "Device is offline; nothing was sent." : "A command is already waiting for confirmation.");
      return [202, result];
    }
    if (action === "DELETE override") {
      hub.setOverride(id, oneOf(item, ACTUATORS, "actuator") as Actuator, null);
      hub.changed(id);
      return [200, hub.snapshot(id)];
    }
    if (action === "POST simulate") {
      if (!device!.simulated) fail(409, "Only simulated devices accept simulation controls.");
      const body = await readBody(req);
      const control: Record<string, unknown> = {};
      if (body.sensor !== undefined) {
        control.sensor = oneOf(body.sensor, SENSORS, "sensor");
        control.broken = body.broken === true;
      }
      if (body.temperature !== undefined) control.temperature = num(body.temperature, "temperature", -10, 55);
      if (body.soil !== undefined) control.soil = num(body.soil, "soil", 0, 100);
      if (body.offlineSeconds !== undefined) control.offlineSeconds = num(body.offlineSeconds, "offlineSeconds", 1, 120);
      if (!Object.keys(control).length) fail(400, "Nothing to simulate.");
      publish(`${TOPIC_ROOT}/${id}/sim`, JSON.stringify(control), false);
      return [202, {}];
    }
    if (action === "GET rules") return [200, db.prepare(`SELECT ${RULE_COLUMNS} FROM rules WHERE device_id = ? ORDER BY id`).all(id)];
    if (action === "POST rules") {
      const { n } = db.prepare("SELECT COUNT(*) AS n FROM rules WHERE device_id = ?").get(id) as { n: number };
      if (n >= 20) fail(409, "Rule limit reached.");
      db.prepare(
        "INSERT INTO rules (device_id, name, sensor, op, threshold, hysteresis, actuator, run_s, enabled) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
      ).run(id, ...ruleFrom(await readBody(req)));
      hub.changed(id);
      return [201, {}];
    }
    if ((action === "PUT rules" || action === "DELETE rules") && item) {
      const ruleId = Number(item);
      if (!db.prepare("SELECT 1 FROM rules WHERE id = ? AND device_id = ?").get(ruleId, id)) fail(404, "Rule not found.");
      if (method === "DELETE") db.prepare("DELETE FROM rules WHERE id = ?").run(ruleId);
      else {
        db.prepare(
          "UPDATE rules SET name = ?, sensor = ?, op = ?, threshold = ?, hysteresis = ?, actuator = ?, run_s = ?, enabled = ?, active = 0 WHERE id = ?",
        ).run(...ruleFrom(await readBody(req)), ruleId);
      }
      // The edited rule starts fresh, so its old alert no longer applies.
      hub.resolveAlert(id, `rule:${ruleId}`);
      hub.changed(id);
      return [200, {}];
    }
    return fail(404, "Not found.");
  }

  async function serveStatic(req: IncomingMessage, res: ServerResponse, path: string) {
    const root = resolve(options.webRoot!);
    let file = join(root, path);
    if (file !== root && !file.startsWith(root + sep)) return res.writeHead(404).end();
    let info = await stat(file).catch(() => null);
    if (!info?.isFile()) {
      file = join(root, "index.html");
      info = await stat(file).catch(() => null);
      if (!info) return res.writeHead(404).end();
    }
    const type = extname(file);
    // Browsers revalidate on every load; the tag spares them the download.
    const headers: Record<string, string> = {
      "content-type": MIME[type] ?? "application/octet-stream",
      "cache-control": "no-cache",
      etag: `W/"${info.size.toString(16)}-${Math.trunc(info.mtimeMs).toString(16)}"`,
      vary: "accept-encoding",
    };
    if (req.headers["if-none-match"] === headers.etag) return res.writeHead(304, headers).end();
    const gzip = COMPRESSIBLE.has(type) && /\bgzip\b/.test(String(req.headers["accept-encoding"] ?? ""));
    if (gzip) headers["content-encoding"] = "gzip";
    res.writeHead(200, headers);
    // pipeline closes both ends on a read error or an aborted download.
    if (gzip) pipeline(createReadStream(file), createGzip(), res, () => {});
    else pipeline(createReadStream(file), res, () => {});
  }

  const server = createServer(async (req, res) => {
    res.setHeader("x-content-type-options", "nosniff");
    res.setHeader("referrer-policy", "no-referrer");
    if (options.corsOrigin) {
      res.setHeader("access-control-allow-origin", options.corsOrigin);
      res.setHeader("access-control-allow-headers", "authorization, content-type");
      res.setHeader("access-control-allow-methods", "GET, POST, PUT, PATCH, DELETE");
      if (req.method === "OPTIONS") return res.writeHead(204).end();
    }
    try {
      const url = URL.parse(req.url ?? "/", "http://localhost") ?? fail(400, "Bad request.");
      if (!url.pathname.startsWith("/api/")) {
        if (options.webRoot && req.method === "GET") return await serveStatic(req, res, url.pathname);
        fail(404, "Not found.");
      }
      const result = await route(req, res, url.pathname, url.searchParams);
      if (result) res.writeHead(result[0], { "content-type": "application/json", "cache-control": "no-store" }).end(JSON.stringify(result[1]));
    } catch (error) {
      const status = error instanceof HttpError ? error.status : 500;
      if (status === 500) console.error(error);
      res.writeHead(status, { "content-type": "application/json" })
        .end(JSON.stringify({ error: status === 500 ? "Internal error." : (error as Error).message }));
    }
  });

  function closeStreams() {
    for (const set of streams.values()) for (const res of set) res.end();
  }

  return { server, emit, closeStreams };
}
