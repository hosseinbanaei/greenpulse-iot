// Device state, command lifecycle, automation and alerts. Transport independent:
// MQTT and HTTP are wired around it in server.mts.
import { randomUUID } from "node:crypto";
import type { DatabaseSync } from "node:sqlite";
import { ACTUATORS, parseDeviceMessage, SENSORS, TOPIC_ROOT, type Actuator, type ActuatorState, type Sensor } from "./protocol.mts";

export type Severity = "info" | "warning" | "critical";

export interface HubOptions {
  db: DatabaseSync;
  publish: (topic: string, payload: string, retain: boolean) => void;
  emit?: (ownerId: number, event: string, data: unknown) => void;
  now?: () => number;
  commandTimeoutMs?: number;
  overrideMs?: number;
}

export interface DeviceRow {
  id: string;
  owner_id: number | null;
  name: string;
  simulated: number;
  online: number;
  last_seen: number | null;
  firmware: string | null;
  sample_ms: number;
  actuators: string;
  latest: string;
  overrides: string;
  pump_run: string | null;
}

export interface RuleRow {
  id: number;
  device_id: string;
  name: string;
  sensor: Sensor;
  op: "above" | "below";
  threshold: number;
  hysteresis: number;
  actuator: Actuator | null;
  run_s: number;
  enabled: number;
  active: number;
}

export type Latest = Partial<Record<Sensor, { value?: number; fault?: string; ts: number }>>;

const RETRY_MS = 15_000;
const TREND_WINDOW_MS = 10 * 60_000;
const UNUSUAL_CHANGE: Partial<Record<Sensor, number>> = { temperature: 6, humidity: 25 };
const PUMP_CHECK_MS = 20_000;

export function createHub(options: HubOptions) {
  const { db, publish } = options;
  const now = options.now ?? Date.now;
  const commandTimeoutMs = options.commandTimeoutMs ?? 5000;
  const overrideMs = options.overrideMs ?? 10 * 60_000;

  const device = (id: string) => db.prepare("SELECT * FROM devices WHERE id = ?").get(id) as DeviceRow | undefined;

  function snapshot(id: string) {
    const d = device(id);
    if (!d) return null;
    const state = JSON.parse(d.actuators) as Partial<Record<Actuator, ActuatorState>>;
    const overrides = JSON.parse(d.overrides) as Partial<Record<Actuator, number>>;
    const pending = db
      .prepare("SELECT id, actuator, turn_on FROM commands WHERE device_id = ? AND status = 'pending'")
      .all(id) as { id: string; actuator: Actuator; turn_on: number }[];
    const actuators = Object.fromEntries(
      ACTUATORS.map((a) => {
        const waiting = pending.find((p) => p.actuator === a);
        const until = overrides[a];
        return [
          a,
          {
            ...(state[a] ?? { on: false, reason: "unknown" }),
            overrideUntil: until && until > now() ? until : null,
            pending: waiting ? { id: waiting.id, on: waiting.turn_on === 1 } : null,
          },
        ];
      }),
    );
    const { n } = db.prepare("SELECT COUNT(*) AS n FROM alerts WHERE device_id = ? AND resolved_at IS NULL").get(id) as {
      n: number;
    };
    const thresholds: Partial<Record<Sensor, number[]>> = {};
    const rules = db.prepare("SELECT sensor, threshold FROM rules WHERE device_id = ? AND enabled = 1").all(id) as unknown as RuleRow[];
    for (const r of rules) (thresholds[r.sensor] ??= []).push(r.threshold);
    return {
      thresholds,
      id: d.id,
      name: d.name,
      simulated: d.simulated === 1,
      online: d.online === 1,
      lastSeen: d.last_seen,
      firmware: d.firmware,
      sampleMs: d.sample_ms,
      readings: JSON.parse(d.latest) as Latest,
      actuators,
      openAlerts: n,
    };
  }

  function changed(id: string) {
    const owner = device(id)?.owner_id;
    if (owner != null) options.emit?.(owner, "device", snapshot(id));
  }

  function openAlert(deviceId: string, key: string, severity: Severity, message: string, momentary = false) {
    const { changes } = db
      .prepare("INSERT OR IGNORE INTO alerts (device_id, key, severity, message, opened_at, resolved_at) VALUES (?, ?, ?, ?, ?, ?)")
      .run(deviceId, key, severity, message, now(), momentary ? now() : null);
    const owner = device(deviceId)?.owner_id;
    if (changes && owner != null) options.emit?.(owner, "alert", { deviceId, severity, message });
  }

  function resolveAlert(deviceId: string, key: string) {
    const { changes } = db
      .prepare("UPDATE alerts SET resolved_at = ? WHERE device_id = ? AND key = ? AND resolved_at IS NULL")
      .run(now(), deviceId, key);
    const owner = device(deviceId)?.owner_id;
    if (changes && owner != null) options.emit?.(owner, "alert", { deviceId });
  }

  function sendCommand(
    deviceId: string,
    actuator: Actuator,
    on: boolean,
    source: "manual" | "rule",
    durationS?: number,
  ): { id: string; status: "pending" } | { error: "offline" | "busy" } {
    const d = device(deviceId);
    // Never queue for an absent device: a late "on" would act on stale intent.
    if (!d?.online) return { error: "offline" };
    const busy = db
      .prepare("SELECT 1 FROM commands WHERE device_id = ? AND actuator = ? AND status = 'pending' AND turn_on = ?")
      .get(deviceId, actuator, on ? 1 : 0);
    if (busy) return { error: "busy" };

    const id = randomUUID();
    db.prepare(
      "INSERT INTO commands (id, device_id, actuator, turn_on, duration_s, source, status, created_at) VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)",
    ).run(id, deviceId, actuator, on ? 1 : 0, durationS ?? null, source, now());
    if (source === "manual") setOverride(deviceId, actuator, now() + overrideMs);
    publish(`${TOPIC_ROOT}/${deviceId}/cmd`, JSON.stringify({ id, actuator, on, durationS }), false);
    changed(deviceId);
    return { id, status: "pending" };
  }

  function setOverride(deviceId: string, actuator: Actuator, until: number | null) {
    const d = device(deviceId);
    if (!d) return;
    const overrides = JSON.parse(d.overrides) as Record<string, number>;
    if (until === null) delete overrides[actuator];
    else overrides[actuator] = until;
    db.prepare("UPDATE devices SET overrides = ? WHERE id = ?").run(JSON.stringify(overrides), deviceId);
  }

  function resolveCommand(deviceId: string, id: string, status: "acked" | "rejected" | "timeout", reason?: string) {
    const command = db
      .prepare("SELECT actuator, turn_on FROM commands WHERE id = ? AND device_id = ? AND status IN ('pending', 'timeout')")
      .get(id, deviceId) as { actuator: Actuator; turn_on: number } | undefined;
    if (!command) return;
    db.prepare("UPDATE commands SET status = ?, reason = ?, resolved_at = ? WHERE id = ?").run(status, reason ?? null, now(), id);
    if (status !== "acked") {
      const what = `${command.actuator} ${command.turn_on ? "on" : "off"}`;
      openAlert(deviceId, `command:${id}`, "warning",
        status === "timeout" ? `No confirmation for "${what}". Actual state is unknown.` : `Device refused "${what}": ${reason?.replaceAll("_", " ")}.`,
        true);
    }
    const owner = device(deviceId)?.owner_id;
    if (owner != null) options.emit?.(owner, "command", { deviceId, id, status, reason: reason ?? null });
  }

  function runRules(d: DeviceRow, latest: Latest) {
    const rules = db.prepare("SELECT * FROM rules WHERE device_id = ? AND enabled = 1").all(d.id) as unknown as RuleRow[];
    const state = JSON.parse(d.actuators) as Partial<Record<Actuator, ActuatorState>>;
    const overrides = JSON.parse(d.overrides) as Partial<Record<Actuator, number>>;
    const automatic = (a: Actuator) => !((overrides[a] ?? 0) > now());

    for (const rule of rules) {
      const value = latest[rule.sensor]?.value;
      const faulty = latest[rule.sensor]?.fault !== undefined;
      if (value === undefined && !faulty) continue;

      const above = rule.op === "above";
      const triggered = value !== undefined && (above ? value > rule.threshold : value < rule.threshold);
      const recovered =
        value !== undefined && (above ? value <= rule.threshold - rule.hysteresis : value >= rule.threshold + rule.hysteresis);

      // A faulty sensor ends the rule: never keep actuating blind.
      const active = rule.active ? !(recovered || faulty) : triggered;
      if (active !== (rule.active === 1)) {
        db.prepare("UPDATE rules SET active = ? WHERE id = ?").run(active ? 1 : 0, rule.id);
        if (!rule.actuator) {
          if (active) openAlert(d.id, `rule:${rule.id}`, "warning", `${rule.name}: ${rule.sensor} is ${value}.`);
          else resolveAlert(d.id, `rule:${rule.id}`);
        } else if (!active && automatic(rule.actuator) && state[rule.actuator]?.on) {
          const stillWanted = db
            .prepare("SELECT 1 FROM rules WHERE device_id = ? AND actuator = ? AND enabled = 1 AND active = 1")
            .get(d.id, rule.actuator);
          if (!stillWanted) sendCommand(d.id, rule.actuator, false, "rule");
        }
      }

      if (active && rule.actuator && automatic(rule.actuator) && !state[rule.actuator]?.on) {
        const recent = db
          .prepare("SELECT 1 FROM commands WHERE device_id = ? AND actuator = ? AND source = 'rule' AND turn_on = 1 AND created_at > ?")
          .get(d.id, rule.actuator, now() - RETRY_MS);
        if (!recent) sendCommand(d.id, rule.actuator, true, "rule", rule.run_s);
      }
    }
  }

  function watchConditions(d: DeviceRow, latest: Latest) {
    for (const sensor of SENSORS) {
      const reading = latest[sensor];
      if (!reading) continue;
      if (reading.fault) {
        openAlert(d.id, `fault:${sensor}`, "critical", `The ${sensor} sensor is unavailable (${reading.fault.replaceAll("_", " ")}).`);
        continue;
      }
      if (reading.value === undefined) continue;
      resolveAlert(d.id, `fault:${sensor}`);

      const limit = UNUSUAL_CHANGE[sensor];
      if (limit === undefined) continue;
      const range = db
        .prepare("SELECT MIN(value) AS low, MAX(value) AS high FROM readings WHERE device_id = ? AND sensor = ? AND ts > ?")
        .get(d.id, sensor, now() - TREND_WINDOW_MS) as { low: number; high: number };
      if (range.high - range.low >= limit) {
        openAlert(d.id, `trend:${sensor}`, "warning", `Unusual ${sensor} swing within the last 10 minutes.`);
      } else {
        resolveAlert(d.id, `trend:${sensor}`);
      }
    }

    // A running pump that does not wet the soil points to an empty tank or a blocked line.
    const pumping = (JSON.parse(d.actuators) as { pump?: ActuatorState }).pump?.on;
    const soil = latest.soil?.value;
    const run = d.pump_run ? (JSON.parse(d.pump_run) as { since: number; soil: number }) : null;
    if (!pumping || soil === undefined) {
      if (run && !pumping) db.prepare("UPDATE devices SET pump_run = NULL WHERE id = ?").run(d.id);
    } else if (!run) {
      db.prepare("UPDATE devices SET pump_run = ? WHERE id = ?").run(JSON.stringify({ since: now(), soil }), d.id);
    } else if (soil - run.soil >= 1) {
      resolveAlert(d.id, "irrigation");
    } else if (now() - run.since >= PUMP_CHECK_MS) {
      openAlert(d.id, "irrigation", "critical", "Pump is running but soil moisture is not rising. Check water supply and lines.");
    }
  }

  function handleMessage(topic: string, payload: string) {
    const [a, b, id, leaf] = topic.split("/");
    if (`${a}/${b}` !== TOPIC_ROOT || !id || !leaf) return;
    const d = device(id);
    if (!d) return;
    const message = parseDeviceMessage(leaf, payload);
    if (!message) {
      if (["status", "telemetry", "state", "ack"].includes(leaf)) console.warn(`Invalid ${leaf} from ${id}`);
      return;
    }

    if (message.type === "status") {
      db.prepare(
        "UPDATE devices SET online = ?, simulated = COALESCE(?, simulated), firmware = COALESCE(?, firmware), last_seen = ? WHERE id = ?",
      ).run(message.online ? 1 : 0, message.simulated === undefined ? null : Number(message.simulated), message.firmware ?? null,
        message.online ? now() : d.last_seen, id);
      if (message.online) {
        resolveAlert(id, "offline");
        publish(`${TOPIC_ROOT}/${id}/config`, JSON.stringify({ sampleMs: d.sample_ms }), true);
      } else {
        openAlert(id, "offline", "critical", "Device is offline. Readings and controls are unavailable.");
      }
    } else if (message.type === "telemetry") {
      const ts = now();
      const latest = JSON.parse(d.latest) as Latest;
      const insert = db.prepare("INSERT INTO readings (device_id, sensor, ts, value) VALUES (?, ?, ?, ?)");
      for (const sensor of SENSORS) {
        const r = message.readings[sensor];
        if (!r) continue;
        if ("v" in r) {
          latest[sensor] = { value: r.v, ts };
          insert.run(id, sensor, ts, r.v);
        } else {
          latest[sensor] = { fault: r.fault, ts };
        }
      }
      db.prepare("UPDATE devices SET latest = ?, last_seen = ? WHERE id = ?").run(JSON.stringify(latest), ts, id);
      watchConditions(d, latest);
      runRules(device(id)!, latest);
    } else if (message.type === "state") {
      db.prepare("UPDATE devices SET actuators = ? WHERE id = ?").run(JSON.stringify(message.actuators), id);
      for (const actuator of ACTUATORS) {
        if (message.actuators[actuator]?.reason === "safety_limit" && !message.actuators[actuator].on) {
          openAlert(id, `limit:${actuator}:${Math.floor(now() / 60_000)}`, "info",
            `The ${actuator} was stopped by its maximum run time.`, true);
        }
      }
    } else {
      resolveCommand(id, message.id, message.ok ? "acked" : "rejected", message.reason);
    }
    changed(id);
  }

  /** Call about once a second. */
  function expireCommands() {
    const late = db
      .prepare("SELECT id, device_id FROM commands WHERE status = 'pending' AND created_at <= ?")
      .all(now() - commandTimeoutMs) as { id: string; device_id: string }[];
    for (const command of late) {
      resolveCommand(command.device_id, command.id, "timeout");
      changed(command.device_id);
    }
  }

  return { handleMessage, sendCommand, setOverride, expireCommands, snapshot, device, changed, resolveAlert };
}

export type Hub = ReturnType<typeof createHub>;
