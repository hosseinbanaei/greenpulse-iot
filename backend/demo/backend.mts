// The GreenPulse backend inside the page: the real API, hub and schema on SQLite in WebAssembly,
// with simulated devices connected directly instead of through an MQTT broker. Everything lives
// in memory, so each visitor has a private copy that a reload resets.
import initSqlJs from "sql.js";
import { Buffer } from "buffer";
import schema from "../migrations/001_init.sql";
import { createApi } from "../src/api.mts";
import { hashPassword, sha256 } from "../src/auth.mts";
import { claimDevice, registerDevice } from "../src/devices.mts";
import { createHub } from "../src/hub.mts";
import { TOPIC_ROOT } from "../src/protocol.mts";
import { simulatedDevice } from "./device.mts";
import { databaseSync } from "./sqlite.mts";

export const DEMO = { email: "demo@greenpulse.local", password: "greenpulse-demo", spareId: "sim-cactus", spareCode: "CACTUS-DEMO" };

export async function startBackend(wasm: { locateFile?: (file: string) => string } = {}) {
  globalThis.Buffer ??= Buffer;
  const sql = await initSqlJs(wasm);
  const memory = new sql.Database();
  memory.exec(`PRAGMA foreign_keys = ON; ${schema}`);
  const db = databaseSync(memory) as any;
  const nodes = new Map<string, ReturnType<typeof simulatedDevice>>();

  // Stands in for the broker: asynchronous, as a real one is.
  const publish = (topic: string, payload: string) => {
    const [, , id, leaf] = topic.split("/");
    queueMicrotask(() => nodes.get(id!)?.message(leaf!, payload));
  };
  let emit: (ownerId: number, event: string, data: unknown) => void = () => {};
  const hub = createHub({ db, publish, emit: (...args) => emit(...args) });
  const api = createApi({ db, hub, publish, allowSignup: true });
  emit = api.emit;

  const userId = Number(
    db.prepare("INSERT INTO users (email, password_hash, created_at) VALUES (?, ?, ?)").run(DEMO.email, hashPassword(DEMO.password), Date.now())
      .lastInsertRowid,
  );
  seed(db, userId);
  for (const id of ["sim-tomato", "sim-herbs", DEMO.spareId]) {
    const node = simulatedDevice((leaf, body) => hub.handleMessage(`${TOPIC_ROOT}/${id}/${leaf}`, JSON.stringify(body)));
    nodes.set(id, node);
    node.connect();
  }
  const clock = setInterval(() => {
    for (const node of nodes.values()) node.tick();
    hub.expireCommands();
  }, 500);

  const handler = (api.server as unknown as { handler: (req: unknown, res: unknown) => Promise<void> }).handler;

  /** One HTTP exchange. `onChunk` receives what a streaming response writes; `close` ends it. */
  function request(method: string, path: string, token: string | null, body: string | null, onChunk?: (chunk: string) => void) {
    let onClose = () => {};
    const response = new Promise<{ status: number; body: string }>((done) => {
      let status = 200;
      const res = {
        setHeader() {},
        writeHead(code: number) {
          status = code;
          if (onChunk && code === 200) done({ status, body: "" });
          return res;
        },
        write: (chunk: string) => onChunk?.(chunk),
        end: (text = "") => done({ status, body: text }),
        on: (_: "close", listener: () => void) => { onClose = listener; },
      };
      void handler({
        method, url: `/api${path}`, headers: token ? { authorization: `Bearer ${token}` } : {}, socket: { remoteAddress: "browser" },
        async *[Symbol.asyncIterator]() { if (body) yield Buffer.from(body); },
      }, res);
    });
    return { response, close: () => onClose() };
  }

  return { request, stop: () => clearInterval(clock) };
}

/** Two claimed greenhouses with a week of history, and one spare for the "add device" flow. */
function seed(db: any, userId: number) {
  const insert = db.prepare("INSERT INTO readings (device_id, sensor, ts, value) VALUES (?, ?, ?, ?)");
  registerDevice(db, DEMO.spareId, true);
  db.prepare("UPDATE devices SET claim_hash = ? WHERE id = ?").run(sha256(DEMO.spareCode), DEMO.spareId);

  for (const [index, [id, name]] of [["sim-tomato", "Tomato house"], ["sim-herbs", "Herb nursery"]].entries()) {
    claimDevice(db, userId, id!, registerDevice(db, id!, true).claimCode, name!);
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
}
