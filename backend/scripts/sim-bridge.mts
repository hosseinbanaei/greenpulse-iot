// Gives the compiled firmware simulator (firmware/.pio/build/sim/program) an
// MQTT connection with the same topics, credentials and last will as an ESP32.
import { spawn } from "node:child_process";
import { join } from "node:path";
import { createInterface } from "node:readline";
import mqtt, { type MqttClient } from "mqtt";
import { TOPIC_ROOT } from "../src/protocol.mts";

export const simBinary = join(import.meta.dirname, "../../firmware/.pio/build/sim/program");

export interface SimOptions {
  id: string;
  password: string;
  url: string;
  speed?: number;
}

export function startSimulator({ id, password, url, speed = 1 }: SimOptions) {
  const child = spawn(simBinary, { env: { SIM_SPEED: String(speed) }, stdio: ["pipe", "pipe", "inherit"] });
  const topic = (leaf: string) => `${TOPIC_ROOT}/${id}/${leaf}`;
  let client: MqttClient;
  let retry: NodeJS.Timeout | undefined;
  let stopped = false;
  const send = (line: string) => !stopped && child.stdin.writable && child.stdin.write(`${line}\n`);

  function connect() {
    client = mqtt.connect(url, {
      clientId: id,
      username: id,
      password,
      reconnectPeriod: 2000,
      queueQoSZero: false,
      will: { topic: topic("status"), payload: Buffer.from(JSON.stringify({ online: false, simulated: true })), qos: 1, retain: true },
    });
    client.on("connect", () => {
      // Subscribe before announcing presence so no command can slip between.
      client.subscribe([topic("cmd"), topic("config"), topic("sim")], { qos: 1 }, () => send("C"));
    });
    client.on("close", () => send("D"));
    client.on("error", (error) => console.error(`${id}: ${error.message}`));
    client.on("message", (received, payload) => {
      const leaf = received.slice(received.lastIndexOf("/") + 1);
      const text = payload.toString().replaceAll("\n", " ");
      if (leaf !== "sim") return void send(`M ${leaf} ${text}`);
      let control: { offlineSeconds?: number };
      try {
        control = JSON.parse(text);
      } catch {
        return;
      }
      if (control.offlineSeconds) {
        // Drop the socket without DISCONNECT, as a power or Wi-Fi loss would.
        client.end(true);
        send("D");
        retry = setTimeout(connect, control.offlineSeconds * 1000);
      } else {
        send(`X ${text}`);
      }
    });
  }

  createInterface({ input: child.stdout }).on("line", (line) => {
    const match = /^P ([01]) (\w+) (.*)$/.exec(line);
    if (match && client.connected) client.publish(topic(match[2]!), match[3]!, { qos: 1, retain: match[1] === "1" });
  });
  connect();

  return {
    send,
    async stop() {
      stopped = true;
      clearTimeout(retry);
      child.kill();
      await client.endAsync(true);
    },
  };
}
