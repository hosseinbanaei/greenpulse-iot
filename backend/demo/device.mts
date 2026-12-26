// A simulated greenhouse node in TypeScript: the behaviour of firmware/lib/gp_core with the
// physics model of firmware/src/sim. The demo cannot run the C++ core, so keep the two in step.
import { ACTUATORS, SENSORS, type Actuator, type Sensor } from "../src/protocol.mts";

const LIMITS = { fan: { maxOnMs: 30 * 60_000, minOffMs: 3000 }, pump: { maxOnMs: 60_000, minOffMs: 10_000 } };
const WATERLOGGED_PCT = 85;

interface State { on: boolean; reason: string; since: number; until: number; offAt: number | null }

export function simulatedDevice(publish: (leaf: string, payload: unknown) => void, now: () => number = Date.now) {
  const world: Record<Sensor, number> = { temperature: 27, humidity: 55, soil: 45, light: 60 };
  const broken = new Set<string>();
  const actuators = Object.fromEntries(ACTUATORS.map((a) => [a, { on: false, reason: "boot", since: 0, until: 0, offAt: null }])) as Record<Actuator, State>;
  const seen: string[] = [];
  let sampleMs = 5000, nextSample = 0, last = now(), elapsed = 0, offlineUntil = 0, connected = false;
  const noise = (scale: number) => scale * (Math.random() * 2 - 1);
  const clamp = (v: number, min: number, max: number) => Math.min(max, Math.max(min, v));

  function step(dt: number) {
    elapsed += dt;
    const sun = 0.5 + 0.5 * Math.sin((elapsed * 2 * Math.PI) / 1200); // a day in 20 minutes
    const fan = actuators.fan.on, pump = actuators.pump.on;
    world.light = 15 + 75 * sun;
    const target = fan ? 22 + 3 * sun : 24 + 12 * sun;
    world.temperature += (target - world.temperature) * (fan ? 0.025 : 0.006) * dt + noise(0.05);
    world.humidity = clamp(world.humidity + ((fan ? 45 : 68) - world.humidity + (pump ? 12 : 0)) * 0.01 * dt + noise(0.2), 5, 99);
    world.soil = clamp(world.soil + (pump ? 0.9 : -(0.03 + 0.001 * Math.max(0, world.temperature - 25))) * dt, 0, 100);
  }

  function publishState() {
    const t = now();
    publish("state", {
      actuators: Object.fromEntries(ACTUATORS.map((a) => {
        const s = actuators[a];
        return [a, { on: s.on, reason: s.reason, ...(s.on ? { remainingS: Math.max(0, Math.ceil((s.until - t) / 1000)) } : {}) }];
      })),
    });
  }

  function set(actuator: Actuator, on: boolean, reason: string) {
    const s = actuators[actuator], t = now();
    Object.assign(s, { on, reason }, on ? { since: t, until: t + LIMITS[actuator].maxOnMs } : { offAt: t });
  }

  function refuse(actuator: Actuator) {
    const s = actuators[actuator];
    if (s.on) return null;
    if (s.offAt !== null && now() < s.offAt + LIMITS[actuator].minOffMs) return "resting";
    if (actuator === "pump" && !broken.has("soil") && world.soil >= WATERLOGGED_PCT) return "soil_saturated";
    return null;
  }

  function connect() {
    connected = true;
    nextSample = now();
    publish("status", { online: true, simulated: true, fw: "1.0.0-sim" });
    publishState();
  }

  function command(body: Record<string, any>) {
    if (seen.includes(body.id)) return;
    seen.push(body.id);
    if (seen.length > 16) seen.shift();
    const actuator = body.actuator as Actuator;
    let error: string | null = null;
    if (body.on) {
      error = refuse(actuator);
      if (!error) {
        if (!actuators[actuator].on) set(actuator, true, "command");
        const s = actuators[actuator];
        const max = s.since + LIMITS[actuator].maxOnMs;
        s.until = body.durationS ? Math.min(max, now() + body.durationS * 1000) : max;
      }
    } else if (actuators[actuator].on) set(actuator, false, "command");
    publish("ack", { id: body.id, ok: !error, ...(error ? { reason: error } : {}) });
    publishState();
  }

  return {
    connect,
    message(leaf: string, payload: string) {
      const body = JSON.parse(payload) as Record<string, any>;
      if (leaf === "sim") {
        if (body.offlineSeconds) {
          connected = false;
          offlineUntil = now() + body.offlineSeconds * 1000;
          publish("status", { online: false, simulated: true }); // the broker's last will
          return;
        }
        if (body.sensor) body.broken ? broken.add(body.sensor) : broken.delete(body.sensor);
        if (body.temperature !== undefined) world.temperature = body.temperature;
        if (body.soil !== undefined) world.soil = body.soil;
      }
      if (!connected) return;
      if (leaf === "config" && body.sampleMs) {
        sampleMs = clamp(body.sampleMs, 500, 600_000);
        nextSample = now();
      }
      if (leaf === "cmd") command(body);
    },
    /** Call a few times a second. */
    tick() {
      const t = now();
      step((t - last) / 1000);
      last = t;
      if (offlineUntil && t >= offlineUntil) {
        offlineUntil = 0;
        connect();
      }
      let changed = false;
      for (const a of ACTUATORS) {
        const s = actuators[a];
        if (s.on && t >= s.until) {
          set(a, false, t >= s.since + LIMITS[a].maxOnMs ? "safety_limit" : "timer");
          changed = true;
        }
      }
      if (connected && t >= nextSample) {
        nextSample = t + sampleMs;
        publish("telemetry", {
          readings: Object.fromEntries(SENSORS.map((s) => [s, broken.has(s) ? { fault: "no_response" } : { v: Math.round(world[s] * 10) / 10 }])),
        });
      }
      if (changed && connected) publishState();
    },
  };
}
