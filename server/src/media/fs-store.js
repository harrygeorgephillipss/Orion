// Media blobs as files in one directory (Node). Uploads stream to a
// temporary file and are renamed into place only when complete.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { pipeline } from 'node:stream/promises';
import { Transform } from 'node:stream';
import { ApiError, badRequest } from '../lib/errors.js';

export class FsMediaStore {
  constructor(dir) {
    this.dir = dir;
    fs.mkdirSync(dir, { recursive: true });
  }

  /** Leaves an upload's body unread (the request is being refused). */
  reject(ctx) {
    ctx.req.resume();
  }

  /**
   * Stores the request body as `id`: exactly `declared` bytes, at most `limit`.
   * `check(head)` sees the first 16 bytes before anything is kept.
   * Returns { size, sha256 }.
   */
  async save(ctx, id, { limit, declared, check }) {
    const tmp = path.join(this.dir, `${id}.part`);
    const hash = crypto.createHash('sha256');
    let size = 0;
    let head = Buffer.alloc(0);
    const meter = new Transform({
      transform(chunk, _enc, cb) {
        size += chunk.length;
        if (size > limit || size > declared) return cb(new ApiError(413, 'payload_too_large', 'Upload larger than declared'));
        if (head.length < 16) head = Buffer.concat([head, chunk.subarray(0, 16 - head.length)]);
        hash.update(chunk);
        cb(null, chunk);
      },
    });
    try {
      await pipeline(ctx.req, meter, fs.createWriteStream(tmp, { mode: 0o600 }));
      if (size !== declared) throw badRequest('incomplete_upload', 'Upload ended early');
      check(head);
      fs.renameSync(tmp, path.join(this.dir, id));
    } catch (e) {
      fs.rm(tmp, { force: true }, () => {});
      throw e;
    }
    return { size, sha256: hash.digest('hex') };
  }

  exists(id) {
    return fs.existsSync(path.join(this.dir, id));
  }

  /** Streams the stored bytes with these headers. */
  async send(ctx, id, headers) {
    ctx.res.writeHead(200, headers);
    await pipeline(fs.createReadStream(path.join(this.dir, id)), ctx.res);
    return { __streamed: true };
  }

  remove(id) {
    fs.rm(path.join(this.dir, id), { force: true }, () => {});
  }
}
