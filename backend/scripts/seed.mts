// Creates the local demo: broker accounts, two simulated greenhouses owned by a
// demo user, and a week of generated history. Safe to run only on an empty database.
import { randomBytes } from "node:crypto";
import { appendFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { hashPassword } from "../src/auth.mts";
import { loadConfig } from "../src/config.mts";
import { openDatabase } from "../src/db.mts";
import { claimDevice, mosquittoPasswordLine, registerDevice } from "../src/devices.mts";

const root = join(import.meta.dirname, "../..");
const config = loadConfig();
const db = openDatabase(config.dbPath);
if (db.prepare("SELECT 1 FROM users").get()) {
  console.log("Database already has users; nothing seeded.");
  process.exit(0);
}

const email = "demo@greenpulse.local";
const password = randomBytes(9).toString("base64url");
const userId = Number(
  db.prepare("INSERT INTO users (email, password_hash, created_at) VALUES (?, ?, ?)").run(email, hashPassword(password), Date.now())
    .lastInsertRowid,
);

const passwd = [mosquittoPasswordLine("backend", config.mqttPassword)];
const simulated: string[] = [];
const insert = db.prepare("INSERT INTO readings (device_id, sensor, ts, value) VALUES (?, ?, ?, ?)");

for (const [index, [id, name]] of [["sim-tomato", "Tomato house"], ["sim-herbs", "Herb nursery"]].entries()) {
  const device = registerDevice(db, id!, true);
  claimDevice(db, userId, id!, device.claimCode, name!);
  passwd.push(mosquittoPasswordLine(id!, device.mqttPassword));
  simulated.push(`${id}:${device.mqttPassword}`);

  db.exec("BEGIN");
  let soil = 55 - index * 8;
  const step = 10 * 60_000;
  for (let ts = Date.now() - 7 * 24 * 3600_000; ts < Date.now() - step; ts += step) {
    const sun = Math.max(0, Math.sin(((new Date(ts).getHours() + new Date(ts).getMinutes() / 60 - 6) / 12) * Math.PI));
    const jitter = () => Math.random() - 0.5;
    soil = soil < 36 ? soil + 24 : soil - 0.12 - sun * 0.22;
    const values = {
      temperature: 18 + index + sun * 12 + jitter(),
      humidity: 72 - sun * 22 + index * 4 + jitter() * 3,
      soil: soil + jitter(),
      light: Math.max(0, sun * 85 + jitter() * 6),
    };
    for (const [sensor, value] of Object.entries(values)) insert.run(id!, sensor, ts, Math.round(value * 10) / 10);
  }
  db.exec("COMMIT");
}
db.close();

writeFileSync(join(root, "broker/passwd"), `${passwd.join("\n")}\n`);
appendFileSync(join(root, ".env"), `SIM_DEVICES=${simulated.join(",")}\nDEMO_EMAIL=${email}\nDEMO_PASSWORD=${password}\n`);
console.log(`Demo account written to .env (DEMO_EMAIL, DEMO_PASSWORD).`);
