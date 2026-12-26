// Provisioning and ownership of devices.
import { pbkdf2Sync, randomBytes } from "node:crypto";
import type { DatabaseSync } from "node:sqlite";
import { sha256 } from "./auth.mts";
import { DEVICE_ID } from "./protocol.mts";

export const DEFAULT_RULES = [
  { name: "Ventilate when hot", sensor: "temperature", op: "above", threshold: 30, hysteresis: 3, actuator: "fan", run_s: 300 },
  { name: "Ventilate when humid", sensor: "humidity", op: "above", threshold: 85, hysteresis: 10, actuator: "fan", run_s: 300 },
  { name: "Irrigate dry soil", sensor: "soil", op: "below", threshold: 35, hysteresis: 10, actuator: "pump", run_s: 20 },
  { name: "Heat stress", sensor: "temperature", op: "above", threshold: 38, hysteresis: 2, actuator: null, run_s: 0 },
  { name: "Frost risk", sensor: "temperature", op: "below", threshold: 8, hysteresis: 2, actuator: null, run_s: 0 },
] as const;

/** A line for Mosquitto's password file (PBKDF2-SHA512 format). */
export function mosquittoPasswordLine(user: string, password: string): string {
  const salt = randomBytes(12);
  const hash = pbkdf2Sync(password, salt, 101, 64, "sha512");
  return `${user}:$7$101$${salt.toString("base64")}$${hash.toString("base64")}`;
}

export function registerDevice(db: DatabaseSync, id: string, simulated: boolean) {
  if (!DEVICE_ID.test(id) || id === "backend") throw new Error(`Invalid device id: ${id}`);
  const claimCode = randomBytes(9).toString("base64url");
  db.prepare(
    "INSERT INTO devices (id, claim_hash, name, simulated) VALUES (?, ?, ?, ?) ON CONFLICT (id) DO UPDATE SET claim_hash = excluded.claim_hash",
  ).run(id, sha256(claimCode), id, simulated ? 1 : 0);
  return { claimCode, mqttPassword: randomBytes(18).toString("base64url") };
}

export function claimDevice(db: DatabaseSync, userId: number, id: string, code: string, name: string): boolean {
  const { changes } = db
    .prepare("UPDATE devices SET owner_id = ?, name = ? WHERE id = ? AND claim_hash = ? AND owner_id IS NULL")
    .run(userId, name, id, sha256(code));
  if (!changes) return false;
  const insert = db.prepare(
    "INSERT INTO rules (device_id, name, sensor, op, threshold, hysteresis, actuator, run_s) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
  );
  for (const r of DEFAULT_RULES) insert.run(id, r.name, r.sensor, r.op, r.threshold, r.hysteresis, r.actuator, r.run_s);
  return true;
}

/** Releases ownership and erases the previous owner's data. */
export function releaseDevice(db: DatabaseSync, id: string) {
  for (const table of ["readings", "rules", "commands", "alerts"]) db.prepare(`DELETE FROM ${table} WHERE device_id = ?`).run(id);
  db.prepare("UPDATE devices SET owner_id = NULL, name = id, overrides = '{}', latest = '{}' WHERE id = ?").run(id);
}
