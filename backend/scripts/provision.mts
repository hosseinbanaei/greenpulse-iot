// Registers a device: broker credentials plus a one-time claim code for the app.
// Usage: npm run provision -- <device-id> [--simulated]
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { loadConfig } from "../src/config.mts";
import { openDatabase } from "../src/db.mts";
import { mosquittoPasswordLine, registerDevice } from "../src/devices.mts";

const [id, flag] = process.argv.slice(2);
if (!id) throw new Error("Usage: npm run provision -- <device-id> [--simulated]");

const passwdFile = process.env.MQTT_PASSWD_FILE ?? join(import.meta.dirname, "../../broker/passwd");

const config = loadConfig();
const db = openDatabase(config.dbPath);
const { claimCode, mqttPassword } = registerDevice(db, id, flag === "--simulated");
db.close();

const lines = existsSync(passwdFile) ? readFileSync(passwdFile, "utf8").split("\n") : [];
const kept = lines.filter((line) => line && !line.startsWith(`${id}:`));
if (!kept.some((line) => line.startsWith("backend:"))) kept.unshift(mosquittoPasswordLine("backend", config.mqttPassword));
writeFileSync(passwdFile, [...kept, mosquittoPasswordLine(id, mqttPassword), ""].join("\n"));

console.log(`Device:        ${id}
MQTT password: ${mqttPassword}
Claim code:    ${claimCode}
These are shown once. Reload the broker: docker compose kill -s HUP broker`);
