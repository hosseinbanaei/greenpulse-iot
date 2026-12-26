// The part of node:sqlite the backend uses, on sql.js (SQLite compiled to WebAssembly).
import type { Database, SqlValue } from "sql.js";

export function databaseSync(db: Database) {
  return {
    exec: (sql: string) => void db.exec(sql),
    prepare(sql: string) {
      const rows = (params: SqlValue[]) => {
        const statement = db.prepare(sql);
        try {
          statement.bind(params);
          const out: Record<string, SqlValue>[] = [];
          while (statement.step()) out.push(statement.getAsObject());
          return out;
        } finally {
          statement.free();
        }
      };
      return {
        all: (...params: SqlValue[]) => rows(params),
        get: (...params: SqlValue[]) => rows(params)[0],
        run(...params: SqlValue[]) {
          rows(params);
          const changes = db.getRowsModified();
          return { changes, lastInsertRowid: db.exec("SELECT last_insert_rowid()")[0]!.values[0]![0] as number };
        },
      };
    },
  };
}
