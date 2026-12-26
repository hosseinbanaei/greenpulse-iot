// Wires the database, the MQTT broker and the HTTP server together.
import { once } from "node:events";
import type { AddressInfo } from "node:net";
import mqtt from "mqtt";
import { createApi } from "./api.mts";
import { openDatabase } from "./db.mts";
import { createHub } from "./hub.mts";
import { TOPIC_ROOT } from "./protocol.mts";

export interface Config {
  dbPath: string;
  mqttUrl: string;
  mqttUser: string;
  mqttPassword: string;
  host: string;
  port: number;
  allowSignup: boolean;
  corsOrigin?: string;
  webRoot?: string;
  commandTimeoutMs?: number;
}

const RETENTION_MS = 30 * 24 * 3600_000;

export async function startApp(config: Config) {
  const db = openDatabase(config.dbPath);
  // Presence is rebuilt from the retained status messages.
  db.exec("UPDATE devices SET online = 0");

  const client = mqtt.connect(config.mqttUrl, {
    username: config.mqttUser,
    password: config.mqttPassword,
    clientId: `greenpulse-backend-${process.pid}`,
    reconnectPeriod: 2000,
    queueQoSZero: false,
  });
  const publish = (topic: string, payload: string, retain: boolean) => {
    // While disconnected the command times out instead of being delivered late.
    if (client.connected) client.publish(topic, payload, { qos: 1, retain });
  };

  let emit: (ownerId: number, event: string, data: unknown) => void = () => {};
  const hub = createHub({ db, publish, emit: (...args) => emit(...args), commandTimeoutMs: config.commandTimeoutMs });
  const api = createApi({ db, hub, publish, ...config });
  emit = api.emit;

  client.on("connect", () => {
    client.subscribe(["status", "telemetry", "state", "ack"].map((leaf) => `${TOPIC_ROOT}/+/${leaf}`), { qos: 1 });
  });
  client.on("message", (topic, payload) => {
    try {
      hub.handleMessage(topic, payload.toString());
    } catch (error) {
      console.error(`Failed to handle ${topic}`, error);
    }
  });
  client.on("error", (error) => console.error("MQTT:", error.message));

  await new Promise<void>((resolve, reject) => {
    const timer = setTimeout(() => {
      client.end(true);
      reject(new Error(`No MQTT broker at ${config.mqttUrl}`));
    }, 10_000);
    client.once("connect", () => {
      clearTimeout(timer);
      resolve();
    });
  });
  api.server.listen(config.port, config.host);
  await once(api.server, "listening");

  const expiry = setInterval(() => hub.expireCommands(), 500);
  const prune = setInterval(() => db.prepare("DELETE FROM readings WHERE ts < ?").run(Date.now() - RETENTION_MS), 3600_000);

  return {
    db,
    port: (api.server.address() as AddressInfo).port,
    async stop() {
      clearInterval(expiry);
      clearInterval(prune);
      api.closeStreams();
      api.server.closeAllConnections();
      api.server.close();
      await client.endAsync();
      db.close();
    },
  };
}
