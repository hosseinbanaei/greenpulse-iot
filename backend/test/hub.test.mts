// Automation, command lifecycle and alerting with a fake clock and no broker.
import assert from "node:assert/strict";
import { beforeEach, test } from "node:test";
import { openDatabase } from "../src/db.mts";
import { claimDevice, registerDevice } from "../src/devices.mts";
import { createHub, type Hub } from "../src/hub.mts";
import { parseDeviceMessage } from "../src/protocol.mts";

let hub: Hub;
let db: ReturnType<typeof openDatabase>;
let clock: number;
let sent: { id: string; actuator: string; on: boolean }[];

const message = (leaf: string, body: unknown) => hub.handleMessage(`gp/v1/gh-1/${leaf}`, JSON.stringify(body));
const telemetry = (readings: Record<string, number | string>) =>
  message("telemetry", {
    readings: Object.fromEntries(Object.entries(readings).map(([k, v]) => [k, typeof v === "number" ? { v } : { fault: v }])),
  });
const state = (fan: boolean, pump = false, reason = "command") =>
  message("state", { actuators: { fan: { on: fan, reason }, pump: { on: pump, reason } } });
const alerts = () =>
  (db.prepare("SELECT key FROM alerts WHERE resolved_at IS NULL ORDER BY key").all() as { key: string }[]).map((a) => a.key);
const lastCommand = () => db.prepare("SELECT * FROM commands ORDER BY rowid DESC LIMIT 1").get() as { id: string; status: string };

beforeEach(() => {
  db = openDatabase(":memory:");
  clock = 1_000_000;
  sent = [];
  db.prepare("INSERT INTO users (id, email, password_hash, created_at) VALUES (1, 'a@b.c', 'x', 0)").run();
  claimDevice(db, 1, "gh-1", registerDevice(db, "gh-1", true).claimCode, "Test house");
  hub = createHub({
    db,
    now: () => clock,
    publish: (topic, payload) => {
      if (topic.endsWith("/cmd")) sent.push(JSON.parse(payload));
    },
  });
  message("status", { online: true, simulated: true });
});

test("heat starts the fan and recovery past the hysteresis stops it", () => {
  telemetry({ temperature: 31 });
  assert.deepEqual(sent.map((c) => [c.actuator, c.on]), [["fan", true]]);
  state(true);
  clock += 1000;
  telemetry({ temperature: 28 });
  assert.equal(sent.length, 1, "28 °C is inside the hysteresis band");
  telemetry({ temperature: 26.9 });
  assert.deepEqual(sent.at(-1) && [sent.at(-1)!.actuator, sent.at(-1)!.on], ["fan", false]);
});

test("dry soil irrigates", () => {
  telemetry({ soil: 30 });
  assert.deepEqual(sent.map((c) => [c.actuator, c.on]), [["pump", true]]);
});

test("a sensor fault stops its actuator and raises an alert", () => {
  telemetry({ temperature: 33 });
  state(true);
  telemetry({ temperature: "no_response" });
  assert.equal(sent.at(-1)!.on, false);
  assert.ok(alerts().includes("fault:temperature"));
  telemetry({ temperature: 24 });
  assert.ok(!alerts().includes("fault:temperature"));
});

test("a manual command holds off automation until the override expires", () => {
  hub.sendCommand("gh-1", "fan", false, "manual");
  message("ack", { id: sent[0]!.id, ok: true });
  telemetry({ temperature: 35 });
  assert.equal(sent.length, 1);
  clock += 11 * 60_000;
  telemetry({ temperature: 35 });
  assert.equal(sent.at(-1)!.on, true);
});

test("a command stays pending until acknowledged and times out otherwise", () => {
  hub.sendCommand("gh-1", "fan", true, "manual");
  assert.equal(hub.snapshot("gh-1")!.actuators.fan!.on, false, "no optimistic state");
  assert.equal(lastCommand().status, "pending");
  assert.deepEqual(hub.sendCommand("gh-1", "fan", true, "manual"), { error: "busy" });
  clock += 6000;
  hub.expireCommands();
  assert.equal(lastCommand().status, "timeout");
  message("ack", { id: lastCommand().id, ok: true });
  assert.equal(lastCommand().status, "acked", "a late acknowledgement corrects the record");
});

test("a refusal is recorded with its reason", () => {
  hub.sendCommand("gh-1", "pump", true, "manual");
  message("ack", { id: sent[0]!.id, ok: false, reason: "soil_saturated" });
  assert.equal(lastCommand().status, "rejected");
});

test("offline devices receive no commands", () => {
  message("status", { online: false });
  assert.deepEqual(hub.sendCommand("gh-1", "fan", true, "manual"), { error: "offline" });
  assert.equal(sent.length, 0);
  assert.ok(alerts().includes("offline"));
  message("status", { online: true });
  assert.ok(!alerts().includes("offline"));
});

test("unusual swings and ineffective irrigation raise alerts", () => {
  telemetry({ temperature: 20 });
  clock += 60_000;
  telemetry({ temperature: 27 });
  assert.ok(alerts().includes("trend:temperature"));
  state(false, true);
  telemetry({ soil: 30 });
  clock += 21_000;
  telemetry({ soil: 30.2 });
  assert.ok(alerts().includes("irrigation"));
});

test("invalid device payloads are rejected", () => {
  for (const payload of ["", "nope", "[]", "null", '{"readings":5}', "x".repeat(3000)]) {
    assert.equal(parseDeviceMessage("telemetry", payload), null);
  }
  assert.deepEqual(parseDeviceMessage("telemetry", '{"readings":{"temperature":{"v":999},"soil":{"v":"wet"},"co2":{"v":1}}}'), {
    type: "telemetry",
    readings: { temperature: { fault: "out_of_range" } },
  });
  hub.handleMessage("gp/v1/unknown/telemetry", '{"readings":{}}');
});
