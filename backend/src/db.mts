import { mkdirSync, readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { DatabaseSync } from "node:sqlite";

const migrations = join(import.meta.dirname, "../migrations");

export function openDatabase(path: string): DatabaseSync {
  if (path !== ":memory:") mkdirSync(dirname(path), { recursive: true });
  const db = new DatabaseSync(path);
  db.exec("PRAGMA foreign_keys = ON; PRAGMA journal_mode = WAL; PRAGMA busy_timeout = 5000;");
  const applied = (db.prepare("PRAGMA user_version").get() as { user_version: number }).user_version;
  const files = readdirSync(migrations).filter((f) => f.endsWith(".sql")).sort();
  for (const [index, file] of files.entries()) {
    if (index < applied) continue;
    db.exec(`BEGIN; ${readFileSync(join(migrations, file), "utf8")}; PRAGMA user_version = ${index + 1}; COMMIT;`);
  }
  return db;
}
