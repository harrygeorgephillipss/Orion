// SQLite inside a Cloudflare Durable Object (ctx.storage.sql), behind the same
// one/all/run/tx interface as database.js. Calls are synchronous here too, so
// a transaction body cannot interleave with another request.
//
// Differences from node:sqlite that this hides:
//  - transactions go through storage.transactionSync (BEGIN/COMMIT are not
//    allowed as SQL);
//  - the schema version lives in a _meta table (PRAGMA user_version is not
//    available);
//  - BLOBs come back as ArrayBuffer and are bound as ArrayBuffer.
import { MIGRATIONS } from './schema.js';

function clean(params) {
  return params.map((p) => {
    if (p === undefined) return null;
    if (p === true) return 1;
    if (p === false) return 0;
    if (p instanceof Uint8Array) return p.buffer.slice(p.byteOffset, p.byteOffset + p.byteLength);
    return p;
  });
}

export class DurableDatabase {
  constructor(storage, { logger } = {}) {
    this.storage = storage;
    this.sql = storage.sql;
    this.depth = 0;
    this.logger = logger;
    try {
      // On by default in Durable Objects; set anyway so the cascades that
      // account deletion relies on can't silently be off.
      this.sql.exec('PRAGMA foreign_keys = ON');
    } catch {
      // Not every PRAGMA is allowed; checkForeignKeys() below verifies.
    }
    this.migrate();
    this.foreignKeys = this.checkForeignKeys();
  }

  migrate() {
    this.sql.exec('CREATE TABLE IF NOT EXISTS _meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
    const row = this.sql.exec("SELECT value FROM _meta WHERE key = 'schema_version'").toArray()[0];
    const current = row ? Number(row.value) : 0;
    for (let v = current; v < MIGRATIONS.length; v++) {
      this.storage.transactionSync(() => {
        this.sql.exec(MIGRATIONS[v]);
        this.sql.exec(
          "INSERT INTO _meta (key, value) VALUES ('schema_version', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
          String(v + 1),
        );
      });
    }
  }

  /** True when a row pointing at a missing parent is refused. */
  checkForeignKeys() {
    try {
      this.storage.transactionSync(() => {
        this.sql.exec(
          "INSERT INTO devices (id, account_id, name, platform, created_at, last_seen_at) VALUES ('__fk_check', '__no_such_account', 'x', 'x', 0, 0)",
        );
        // Got here: not enforced. Undo the insert.
        throw new Error('__fk_off');
      });
    } catch (e) {
      if (String(e?.message).includes('__fk_off')) {
        this.logger?.error('foreign_keys_not_enforced', {});
        return false;
      }
      return true;
    }
    return true;
  }

  meta(key) {
    return this.sql.exec('SELECT value FROM _meta WHERE key = ?', key).toArray()[0]?.value ?? null;
  }

  setMeta(key, value) {
    this.sql.exec('INSERT INTO _meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value', key, String(value));
  }

  one(sql, ...params) {
    return this.sql.exec(sql, ...clean(params)).toArray()[0];
  }

  all(sql, ...params) {
    return this.sql.exec(sql, ...clean(params)).toArray();
  }

  run(sql, ...params) {
    const cursor = this.sql.exec(sql, ...clean(params));
    cursor.toArray();
    let changes = cursor.rowsWritten;
    try {
      changes = this.sql.exec('SELECT changes() AS n').toArray()[0].n;
    } catch {
      // rowsWritten is the fallback; it also counts index rows, so it is
      // only ever used as "did anything change".
    }
    return { changes };
  }

  /** Runs fn inside a transaction (nesting is flattened). fn must be synchronous. */
  tx(fn) {
    if (this.depth > 0) return fn();
    this.depth++;
    try {
      return this.storage.transactionSync(() => {
        const result = fn();
        if (result && typeof result.then === 'function') throw new Error('transaction body must be synchronous');
        return result;
      });
    } finally {
      this.depth--;
    }
  }

  close() {}
}
