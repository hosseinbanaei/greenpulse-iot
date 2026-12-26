// Device protocol v1. Topics are gp/v1/<deviceId>/<leaf>.
export const SENSORS = ["temperature", "humidity", "soil", "light"] as const;
export const ACTUATORS = ["fan", "pump"] as const;
export type Sensor = (typeof SENSORS)[number];
export type Actuator = (typeof ACTUATORS)[number];

export const TOPIC_ROOT = "gp/v1";
export const DEVICE_ID = /^[a-z0-9][a-z0-9-]{1,31}$/;

const RANGE: Record<Sensor, [number, number]> = {
  temperature: [-20, 60],
  humidity: [0, 100],
  soil: [0, 100],
  light: [0, 100],
};

export type Reading = { v: number } | { fault: string };
export type ActuatorState = { on: boolean; reason: string; remainingS?: number };

export type DeviceMessage =
  | { type: "status"; online: boolean; simulated?: boolean; firmware?: string }
  | { type: "telemetry"; readings: Partial<Record<Sensor, Reading>> }
  | { type: "state"; actuators: Partial<Record<Actuator, ActuatorState>> }
  | { type: "ack"; id: string; ok: boolean; reason?: string };

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const text = (v: unknown, max = 40): string | undefined => (typeof v === "string" ? v.slice(0, max) : undefined);

/** Returns null for anything that does not match the protocol. */
export function parseDeviceMessage(leaf: string, payload: string): DeviceMessage | null {
  if (payload.length > 2048) return null;
  let body: unknown;
  try {
    body = JSON.parse(payload);
  } catch {
    return null;
  }
  if (!isObject(body)) return null;

  if (leaf === "status" && typeof body.online === "boolean") {
    return {
      type: "status",
      online: body.online,
      simulated: typeof body.simulated === "boolean" ? body.simulated : undefined,
      firmware: text(body.fw),
    };
  }
  if (leaf === "telemetry" && isObject(body.readings)) {
    const readings: Partial<Record<Sensor, Reading>> = {};
    for (const sensor of SENSORS) {
      const r = body.readings[sensor];
      if (!isObject(r)) continue;
      const fault = text(r.fault);
      const [min, max] = RANGE[sensor];
      if (fault) readings[sensor] = { fault };
      else if (typeof r.v === "number" && Number.isFinite(r.v)) {
        readings[sensor] = r.v >= min && r.v <= max ? { v: r.v } : { fault: "out_of_range" };
      }
    }
    return { type: "telemetry", readings };
  }
  if (leaf === "state" && isObject(body.actuators)) {
    const actuators: Partial<Record<Actuator, ActuatorState>> = {};
    for (const id of ACTUATORS) {
      const a = body.actuators[id];
      if (!isObject(a) || typeof a.on !== "boolean") continue;
      actuators[id] = {
        on: a.on,
        reason: text(a.reason) ?? "unknown",
        remainingS: typeof a.remainingS === "number" ? a.remainingS : undefined,
      };
    }
    return { type: "state", actuators };
  }
  if (leaf === "ack" && typeof body.id === "string" && typeof body.ok === "boolean") {
    return { type: "ack", id: body.id, ok: body.ok, reason: text(body.reason) };
  }
  return null;
}
