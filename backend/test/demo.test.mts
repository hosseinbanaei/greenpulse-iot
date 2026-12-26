// The in-page backend of the browser demo, bundled as the browser gets it and run here.
import assert from "node:assert/strict";
import { rmSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";
import { build } from "esbuild";
// @ts-expect-error plain JavaScript without types
import { here, shared } from "../demo/options.mjs";

test("the demo account reads seeded greenhouses and claims the spare one", async () => {
  // Inside the package so that the external sql.js still resolves.
  const outfile = fileURLToPath(new URL("../node_modules/.cache/demo-test.mjs", import.meta.url));
  await build({ ...shared, entryPoints: [join(here, "backend.mts")], outfile, format: "esm", platform: "node", external: ["sql.js"] });
  const { startBackend, DEMO } = await import(pathToFileURL(outfile).href);
  const backend = await startBackend();
  try {
    const call = async (method: string, path: string, token: string | null, body?: object) => {
      const { status, body: text } = await backend.request(method, path, token, body ? JSON.stringify(body) : null).response;
      return { status, body: JSON.parse(text) };
    };
    assert.equal((await call("POST", "/auth/login", null, { email: DEMO.email, password: "wrong-password" })).status, 401);
    const login = await call("POST", "/auth/login", null, { email: DEMO.email, password: DEMO.password });
    assert.equal(login.status, 200);
    const token = login.body.token as string;
    assert.equal((await call("GET", "/devices", null)).status, 401);
    assert.equal((await call("GET", "/devices", token)).body.length, 2);
    assert.equal((await call("POST", "/devices/claim", token, { deviceId: DEMO.spareId, code: DEMO.spareCode, name: "Cactus" })).status < 300, true);
    assert.equal((await call("GET", "/devices", token)).body.length, 3);
  } finally {
    backend.stop();
    rmSync(outfile, { force: true });
  }
});
