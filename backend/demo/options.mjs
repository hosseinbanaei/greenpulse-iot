// esbuild settings that replace the Node modules the backend imports.
import { join } from "node:path";
import { fileURLToPath } from "node:url";

export const here = fileURLToPath(new URL(".", import.meta.url));

export const shared = {
  bundle: true,
  loader: { ".sql": "text" },
  plugins: [{
    name: "node-stand-ins",
    setup: (b) => b.onResolve({ filter: /^node:/ }, ({ path }) => ({ path: join(here, path === "node:crypto" ? "crypto.mts" : "node-stubs.mts") })),
  }],
};
