// HTTP layer alone: no broker and no simulator.
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { get } from "node:http";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";
import { createApi } from "../src/api.mts";
import { openDatabase } from "../src/db.mts";
import { claimDevice, registerDevice } from "../src/devices.mts";
import { createHub } from "../src/hub.mts";

const dir = mkdtempSync(join(tmpdir(), "greenpulse-api-"));
const webRoot = join(dir, "web");
const db = openDatabase(":memory:");
const hub = createHub({ db, publish: () => {} });
const api = createApi({ db, hub, publish: () => {}, allowSignup: true, webRoot });
let port: number;
let token: string;

// node:http sends the path untouched, unlike fetch.
const raw = (path: string, headers: Record<string, string> = {}) =>
  new Promise<{ status: number; headers: Record<string, unknown>; body: Buffer }>((done, reject) => {
    get({ host: "127.0.0.1", port, path, headers }, (res) => {
      const chunks: Buffer[] = [];
      res.on("data", (chunk) => chunks.push(chunk));
      res.on("end", () => done({ status: res.statusCode!, headers: res.headers, body: Buffer.concat(chunks) }));
    }).on("error", reject);
  });

async function call(method: string, path: string, body?: unknown) {
  const res = await fetch(`http://127.0.0.1:${port}/api${path}`, {
    method,
    headers: { authorization: `Bearer ${token}` },
    body: body === undefined ? null : typeof body === "string" ? body : JSON.stringify(body),
  });
  return { status: res.status, body: (await res.json()) as Record<string, unknown> };
}

before(async () => {
  mkdirSync(webRoot);
  writeFileSync(join(webRoot, "index.html"), "<!doctype html><title>app</title>");
  writeFileSync(join(webRoot, "main.js"), "// app\n".repeat(500));
  writeFileSync(join(dir, "secret.txt"), "secret");
  await new Promise<void>((done) => api.server.listen(0, "127.0.0.1", done));
  port = (api.server.address() as AddressInfo).port;
  token = (await call("POST", "/auth/register", { email: "a@example.com", password: "a-long-password" })).body.token as string;
});

after(() => {
  api.server.closeAllConnections();
  api.server.close();
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

test("static files are compressed, revalidated and confined to the web root", async () => {
  const first = await raw("/main.js", { "accept-encoding": "gzip" });
  assert.equal(first.headers["content-encoding"], "gzip");
  assert.ok(first.body.length < 200);
  const again = await raw("/main.js", { "if-none-match": String(first.headers.etag) });
  assert.equal(again.status, 304);
  assert.equal(again.body.length, 0);
  assert.equal((await raw("/main.js")).body.length, 3500);
  assert.match((await raw("/devices/anything")).body.toString(), /<title>app/);
  for (const path of ["/../secret.txt", "/%2e%2e/secret.txt", "/..%2fsecret.txt"]) {
    assert.doesNotMatch((await raw(path)).body.toString(), /^secret/, path);
  }
});

test("an unparseable request target is a client error", async () => {
  assert.equal((await raw("//")).status, 400);
});

test("malformed and out-of-range input is refused", async () => {
  const { claimCode } = registerDevice(db, "gh-api", true);
  const userId = (db.prepare("SELECT id FROM users").get() as { id: number }).id;
  claimDevice(db, userId, "gh-api", claimCode, "Bench");
  const rule = { name: "r", sensor: "soil", op: "below", threshold: 30, hysteresis: 5, actuator: "pump", runSeconds: 20 };
  for (const [method, path, body] of [
    ["POST", "/devices/gh-api/rules", "not json"],
    ["POST", "/devices/gh-api/rules", { ...rule, runSeconds: 61 }],
    ["POST", "/devices/gh-api/rules", { ...rule, sensor: "constructor" }],
    ["PATCH", "/devices/gh-api", { sampleMs: 1 }],
    ["GET", "/devices/gh-api/history?sensor=soil&hours=abc", undefined],
    ["POST", "/devices/gh-api/commands", { actuator: "fan", on: "yes" }],
  ] as const) {
    assert.equal((await call(method, path, body)).status, 400, `${method} ${path} ${JSON.stringify(body)}`);
  }
  assert.equal((await call("POST", "/devices/gh-api/rules", "x".repeat(9000))).status, 413);
});

test("removing a device erases its data", async () => {
  db.prepare("INSERT INTO readings (device_id, sensor, ts, value) VALUES ('gh-api', 'soil', 1, 1)").run();
  assert.equal((await call("DELETE", "/devices/gh-api")).status, 200);
  for (const table of ["readings", "rules"]) {
    assert.equal((db.prepare(`SELECT COUNT(*) AS n FROM ${table}`).get() as { n: number }).n, 0, table);
  }
  assert.equal((await call("GET", "/devices/gh-api")).status, 404);
});

test("repeated sign-in attempts are limited", async () => {
  const attempt = () => call("POST", "/auth/login", { email: "a@example.com", password: "wrong-password" });
  for (let i = 0; i < 9; i++) assert.equal((await attempt()).status, 401);
  assert.equal((await attempt()).status, 429);
});
