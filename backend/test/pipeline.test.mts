// End to end: firmware simulator → Mosquitto (with the project ACL) → backend → HTTP API.
// Needs Docker and a built simulator (cd ../firmware && pio run -e sim).
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdtempSync, rmSync, writeFileSync, chmodSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import mqtt from "mqtt";
import { startSimulator } from "../scripts/sim-bridge.mts";
import { startApp } from "../src/app.mts";
import { openDatabase } from "../src/db.mts";
import { mosquittoPasswordLine, registerDevice } from "../src/devices.mts";

const broker = join(import.meta.dirname, "../../broker");
const password = "test-password-123";
const dir = mkdtempSync(join(tmpdir(), "greenpulse-"));
const dbPath = join(dir, "test.db");
let container: string;
let url: string;
let app: Awaited<ReturnType<typeof startApp>>;
let simulator: ReturnType<typeof startSimulator>;
let base: string;
let token: string;
let claimCode: string;
let spyPassword: string;

// Response bodies are asserted field by field, so they are left loosely typed.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Json = any;

async function api(method: string, path: string, body?: unknown, auth = token) {
  const res = await fetch(`${base}/api${path}`, {
    method,
    headers: { authorization: `Bearer ${auth}`, "content-type": "application/json" },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, body: (await res.json()) as Json };
}

async function until<T>(what: string, probe: () => Promise<T | undefined | false>, ms = 15_000): Promise<T> {
  const deadline = Date.now() + ms;
  while (Date.now() < deadline) {
    const value = await probe();
    if (value) return value;
    await sleep(200);
  }
  throw new Error(`Timed out waiting for ${what}`);
}

const device = async () => (await api("GET", "/devices/gh-test")).body;
const commandStatus = (id: string) => async () => {
  const found = (await api("GET", "/devices/gh-test/commands")).body.find((c: Json) => c.id === id);
  return found && found.status !== "pending" && found;
};

before(async () => {
  const db = openDatabase(dbPath);
  const credentials = registerDevice(db, "gh-test", true);
  claimCode = credentials.claimCode;
  spyPassword = registerDevice(db, "gh-spy", true).mqttPassword;
  db.close();

  for (const file of ["mosquitto.conf", "acl"]) copyFileSync(join(broker, file), join(dir, file));
  writeFileSync(
    join(dir, "passwd"),
    [mosquittoPasswordLine("backend", password), mosquittoPasswordLine("gh-test", credentials.mqttPassword), mosquittoPasswordLine("gh-spy", spyPassword), ""].join("\n"),
  );
  chmodSync(dir, 0o755);
  container = execFileSync("docker", ["run", "-d", "--rm", "-p", "127.0.0.1::1883", "-v", `${dir}:/mosquitto/config:ro`, "eclipse-mosquitto:2"])
    .toString().trim();
  url = `mqtt://${execFileSync("docker", ["port", container, "1883"]).toString().trim().split("\n")[0]}`;

  const start = () =>
    startApp({ dbPath, mqttUrl: url, mqttUser: "backend", mqttPassword: password, host: "127.0.0.1", port: 0, allowSignup: true, commandTimeoutMs: 2000 });
  app = await until("broker", () => start().catch(() => undefined));
  base = `http://127.0.0.1:${app.port}`;
  simulator = startSimulator({ id: "gh-test", password: credentials.mqttPassword, url });
  token = (await api("POST", "/auth/register", { email: "grower@example.com", password: "a-long-password" })).body.token;
});

after(async () => {
  await simulator?.stop();
  await app?.stop();
  if (container) execFileSync("docker", ["rm", "-f", container], { stdio: "ignore" });
  rmSync(dir, { recursive: true, force: true });
});

test("the API requires a session and a valid claim code", async () => {
  assert.equal((await api("GET", "/devices", undefined, "forged")).status, 401);
  assert.equal((await api("GET", "/devices/gh-test")).status, 404, "unclaimed devices are invisible");
  assert.equal((await api("POST", "/devices/claim", { deviceId: "gh-test", code: "wrong", name: "x" })).status, 404);
  assert.equal((await api("POST", "/devices/claim", { deviceId: "gh-test", code: claimCode, name: "Bench" })).status, 201);
  const other = (await api("POST", "/auth/register", { email: "other@example.com", password: "a-long-password" })).body.token;
  assert.equal((await api("GET", "/devices/gh-test", undefined, other)).status, 404);
  assert.equal((await api("POST", "/devices/gh-test/commands", { actuator: "fan", on: true }, other)).status, 404);
});

test("telemetry reaches the dashboard and history, and is pushed live", async () => {
  const stream = await fetch(`${base}/api/events`, { headers: { authorization: `Bearer ${token}` } });
  const reader = stream.body!.getReader();
  await api("PATCH", "/devices/gh-test", { sampleMs: 1000 });
  const d = await until("readings", async () => {
    const snapshot = await device();
    return snapshot.online && snapshot.readings.temperature?.value !== undefined && snapshot;
  });
  assert.equal(d.simulated, true);
  let pushed = "";
  while (!pushed.includes("event: device")) pushed += new TextDecoder().decode((await reader.read()).value);
  await reader.cancel();
  const history = (await api("GET", "/devices/gh-test/history?sensor=temperature&hours=1")).body;
  assert.ok(history.length >= 1);
});

test("a command is confirmed by the device before the state changes", async () => {
  const sent = await api("POST", "/devices/gh-test/commands", { actuator: "fan", on: true, durationS: 30 });
  assert.equal(sent.status, 202);
  assert.equal((await until("ack", commandStatus(sent.body.id))).status, "acked");
  await until("fan on", async () => (await device()).actuators.fan.on);
});

test("automation irrigates dry soil and a sensor failure is reported", async () => {
  await api("POST", "/devices/gh-test/simulate", { soil: 20 });
  await until("pump on", async () => (await device()).actuators.pump.on);
  await api("POST", "/devices/gh-test/simulate", { sensor: "humidity", broken: true });
  await until("fault alert", async () => (await api("GET", "/alerts")).body.some((a: Json) => a.message.includes("humidity sensor")));
  await api("POST", "/devices/gh-test/simulate", { sensor: "humidity", broken: false });
  await until("recovery", async () => (await device()).readings.humidity.value !== undefined);
});

test("a lost device goes offline, refuses commands and reconnects", async () => {
  await api("POST", "/devices/gh-test/simulate", { offlineSeconds: 4 });
  await until("offline", async () => !(await device()).online);
  assert.equal((await api("POST", "/devices/gh-test/commands", { actuator: "fan", on: false })).status, 409);
  await until("back online", async () => (await device()).online);
});

test("the broker refuses bad passwords and confines a device to its own topics", async () => {
  const bad = mqtt.connect(url, { username: "gh-test", password: "not-the-password", reconnectPeriod: 0 });
  const refused = await new Promise<boolean>((resolve) => {
    bad.once("connect", () => resolve(false));
    bad.once("error", () => resolve(true));
  });
  bad.end(true);
  assert.ok(refused);

  const before = (await device()).readings.temperature;
  const spy = await mqtt.connectAsync(url, { username: "gh-spy", password: spyPassword });
  const overheard: string[] = [];
  spy.on("message", (topic) => overheard.push(topic));
  await spy.subscribeAsync("gp/v1/gh-test/#").catch(() => undefined);
  await spy.publishAsync("gp/v1/gh-test/status", JSON.stringify({ online: false }), { qos: 1 });
  await api("POST", "/devices/gh-test/commands", { actuator: "fan", on: false });
  await sleep(1500);
  await spy.endAsync();
  assert.deepEqual(overheard, []);
  assert.equal((await device()).online, true, "the forged status was dropped");
  assert.ok((await device()).readings.temperature.ts >= before.ts);
});
