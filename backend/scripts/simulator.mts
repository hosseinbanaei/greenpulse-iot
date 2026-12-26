// Runs one simulated node per entry in SIM_DEVICES ("id:password,id:password").
import { existsSync } from "node:fs";
import { simBinary, startSimulator } from "./sim-bridge.mts";

if (!existsSync(simBinary)) throw new Error("Build the simulator first: cd ../firmware && pio run -e sim");
const devices = (process.env.SIM_DEVICES ?? "").split(",").filter(Boolean);
if (!devices.length) throw new Error("SIM_DEVICES is empty. Run scripts/setup.sh.");

const nodes = devices.map((entry) => {
  const [id, password] = entry.split(":") as [string, string];
  console.log(`Simulating ${id}`);
  return startSimulator({ id, password, url: process.env.MQTT_URL ?? "mqtt://127.0.0.1:18830", speed: Number(process.env.SIM_SPEED ?? 1) });
});

for (const signal of ["SIGINT", "SIGTERM"]) {
  process.once(signal, () => void Promise.all(nodes.map((n) => n.stop())).then(() => process.exit(0)));
}
