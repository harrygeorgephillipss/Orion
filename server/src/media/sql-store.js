// Media blobs inside the Durable Object's SQLite database (Cloudflare), split
// into parts below the 2 MB row limit. Uploads are read as a stream and written
// part by part, so a large file never sits whole in memory; a failed upload
// leaves nothing behind.
import { createHash } from 'node:crypto';
import { ApiError, badRequest } from '../lib/errors.js';

export const PART_BYTES = 1024 * 1024;

export class SqlMediaStore {
  constructor(sql) {
    this.sql = sql;
    sql.exec(`CREATE TABLE IF NOT EXISTS media_parts (
      media_id TEXT NOT NULL,
      part INTEGER NOT NULL,
      data BLOB NOT NULL,
      PRIMARY KEY (media_id, part)
    )`);
  }

  reject() {
    // Nothing to drain: an unread request body is simply dropped.
  }

  async save(ctx, id, { limit, declared, check }) {
    const body = ctx.request.body;
    if (!body) throw badRequest('incomplete_upload', 'Upload ended early');
    const reader = body.getReader();
    const hash = createHash('sha256');
    let size = 0;
    let part = 0;
    let checked = false;
    let buf = new Uint8Array(PART_BYTES);
    let fill = 0;
    const flush = () => {
      if (fill === 0) return;
      this.sql.exec('INSERT INTO media_parts (media_id, part, data) VALUES (?, ?, ?)', id, part++, buf.buffer.slice(0, fill));
      fill = 0;
    };
    try {
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        const chunk = value instanceof Uint8Array ? value : new Uint8Array(value);
        size += chunk.length;
        if (size > limit || size > declared) throw new ApiError(413, 'payload_too_large', 'Upload larger than declared');
        hash.update(chunk);
        let off = 0;
        while (off < chunk.length) {
          const n = Math.min(PART_BYTES - fill, chunk.length - off);
          buf.set(chunk.subarray(off, off + n), fill);
          fill += n;
          off += n;
          if (!checked && (fill >= 16 || part > 0)) {
            check(buf.subarray(0, Math.min(fill, 16)));
            checked = true;
          }
          if (fill === PART_BYTES) {
            flush();
            buf = new Uint8Array(PART_BYTES);
          }
        }
      }
      if (size !== declared) throw badRequest('incomplete_upload', 'Upload ended early');
      if (!checked) check(buf.subarray(0, fill));
      flush();
    } catch (e) {
      reader.cancel().catch(() => {});
      this.remove(id);
      throw e;
    }
    return { size, sha256: hash.digest('hex') };
  }

  exists(id) {
    return this.sql.exec('SELECT 1 AS x FROM media_parts WHERE media_id = ? AND part = 0', id).toArray().length > 0;
  }

  async send(_ctx, id, headers) {
    const sql = this.sql;
    const size = Number(headers['Content-Length']);
    const parts = sql.exec('SELECT COUNT(*) AS n FROM media_parts WHERE media_id = ?', id).toArray()[0].n;
    // A fixed-length stream keeps Content-Length (download progress) while
    // reading one part at a time.
    const { readable, writable } = new FixedLengthStream(size);
    const writer = writable.getWriter();
    (async () => {
      try {
        for (let i = 0; i < parts; i++) {
          const row = sql.exec('SELECT data FROM media_parts WHERE media_id = ? AND part = ?', id, i).toArray()[0];
          if (!row) throw new Error('missing media part');
          await writer.write(new Uint8Array(row.data));
        }
        await writer.close();
      } catch (e) {
        await writer.abort(e).catch(() => {});
      }
    })();
    return { __response: new Response(readable, { status: 200, headers }) };
  }

  remove(id) {
    this.sql.exec('DELETE FROM media_parts WHERE media_id = ?', id);
  }

  /** Bytes used by stored media (for the status page). */
  bytes() {
    return this.sql.exec('SELECT COALESCE(SUM(LENGTH(data)), 0) AS n FROM media_parts').toArray()[0].n;
  }
}
