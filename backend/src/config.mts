import { join, resolve } from "node:path";
import type { Config } from "./app.mts";

const root = resolve(import.meta.dirname, "../..");

export function loadConfig(env = process.env): Config {
  const required = (name: string) => {
    const value = env[name];
    if (!value) throw new Error(`Missing environment variable ${name}. See .env.example.`);
    return value;
  };
  return {
    dbPath: env.DB_PATH ?? join(root, "data/greenpulse.db"),
    mqttUrl: env.MQTT_URL ?? "mqtt://127.0.0.1:18830",
    mqttUser: "backend",
    mqttPassword: required("MQTT_BACKEND_PASSWORD"),
    host: env.HOST ?? "127.0.0.1",
    port: Number(env.PORT ?? 8787),
    allowSignup: env.ALLOW_SIGNUP === "true",
    corsOrigin: env.CORS_ORIGIN || undefined,
    webRoot: env.WEB_ROOT || join(root, "app/build/web"),
  };
}
