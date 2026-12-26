import { startApp } from "./app.mts";
import { loadConfig } from "./config.mts";

const config = loadConfig();
const app = await startApp(config);
console.log(`GreenPulse API on http://${config.host}:${app.port}`);

for (const signal of ["SIGINT", "SIGTERM"]) {
  process.once(signal, () => void app.stop().then(() => process.exit(0)));
}
