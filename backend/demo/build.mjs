// Bundles the in-browser backend into the built web app and loads it before the app starts.
import { build } from "esbuild";
import { copyFileSync, readFileSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { join } from "node:path";
import { here, shared } from "./options.mjs";

const web = process.argv[2] ?? join(here, "../../app/build/web");
const require = createRequire(import.meta.url);

await build({
  entryPoints: [join(here, "browser.mts")],
  outfile: join(web, "demo-backend.js"),
  ...shared,
  minify: true,
  format: "iife",
  platform: "browser",
  target: "es2022",
  // sql.js checks for Node before it does anything in a browser.
  external: ["fs", "path", "crypto"],
});
copyFileSync(require.resolve("sql.js/dist/sql-wasm-browser.wasm"), join(web, "sql-wasm-browser.wasm"));

const index = join(web, "index.html");
const html = readFileSync(index, "utf8");
const marker = '<script src="flutter_bootstrap.js" async></script>';
if (!html.includes(marker)) throw new Error("index.html no longer has the bootstrap tag");
writeFileSync(index, html.replace(marker, `<script src="demo-backend.js"></script>\n  ${marker}`));
