// Media blobs. Message attachments are encrypted on the device before upload
// (application/octet-stream); the server stores and serves opaque bytes to
// conversation members only. Story, avatar and Circle media are not E2EE and
// are served only to people the corresponding audience rules allow.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { pipeline } from 'node:stream/promises';
import { Transform } from 'node:stream';
import { randomId } from '../lib/security.js';
import { ApiError, badRequest, notFound } from '../lib/errors.js';
import { audienceAllows, isBlockedEither, isCircleMember } from './graph.js';
import { memberOf } from './conversations.js';

const LIMITS = {
  message: 100 * 1024 * 1024,
  story: 40 * 1024 * 1024,
  avatar: 5 * 1024 * 1024,
  circle: 25 * 1024 * 1024,
};

const PUBLIC_TYPES = {
  story: ['image/jpeg', 'image/png', 'image/webp', 'video/mp4'],
  avatar: ['image/jpeg', 'image/png', 'image/webp'],
  circle: ['image/jpeg', 'image/png', 'image/webp', 'image/gif', 'video/mp4', 'application/pdf'],
};

/** Checks that the leading bytes match the declared type (blocks type spoofing). */
export function sniffMatches(mime, head) {
  const at = (o, s) => head.length >= o + s.length && head.subarray(o, o + s.length).equals(Buffer.from(s, 'latin1'));
  switch (mime) {
    case 'image/jpeg': return head[0] === 0xff && head[1] === 0xd8 && head[2] === 0xff;
    case 'image/png': return at(0, '\x89PNG\r\n\x1a\n');
    case 'image/gif': return at(0, 'GIF87a') || at(0, 'GIF89a');
    case 'image/webp': return at(0, 'RIFF') && at(8, 'WEBP');
    case 'video/mp4': return at(4, 'ftyp');
    case 'application/pdf': return at(0, '%PDF-');
    case 'application/octet-stream': return true;
    default: return false;
  }
}

export function canAccessMedia(db, viewerId, media, now) {
  if (media.owner_id === viewerId) return true;
  switch (media.purpose) {
    case 'message': {
      const m = media.conversation_id && memberOf(db, media.conversation_id, viewerId);
      return !!m && (m.state === 'active' || m.state === 'request');
    }
    case 'avatar':
      return !isBlockedEither(db, viewerId, media.owner_id);
    case 'story': {
      const stories = db.all(
        `SELECT s.* FROM stories s WHERE s.media_id = ? AND s.deleted_at IS NULL
           AND (s.expires_at > ? OR EXISTS (SELECT 1 FROM highlight_items h WHERE h.story_id = s.id))`,
        media.id, now,
      );
      return stories.some((s) => audienceAllows(db, {
        viewerId, ownerId: s.owner_id, audience: s.audience, listId: s.audience_list_id, storyId: s.id, circleId: s.circle_id,
      }));
    }
    case 'circle': {
      const c = db.one('SELECT visibility FROM circles WHERE id = ?', media.circle_id);
      return !!c && (c.visibility === 'public' || isCircleMember(db, media.circle_id, viewerId));
    }
    default:
      return false;
  }
}

export function deleteMediaFile(config, id) {
  fs.rm(path.join(config.mediaDir, id), { force: true }, () => {});
}

export function registerMediaRoutes(router, { db, config }) {
  fs.mkdirSync(config.mediaDir, { recursive: true });

  router.post('/v1/media', async (ctx) => {
    const purpose = ctx.query.get('purpose');
    if (!LIMITS[purpose]) throw badRequest('invalid_field', 'purpose must be message, story, avatar or circle', { field: 'purpose' });
    const mime = String(ctx.req.headers['content-type'] || '').split(';')[0].trim().toLowerCase();
    const allowed = purpose === 'message' ? ['application/octet-stream'] : PUBLIC_TYPES[purpose];
    if (!allowed.includes(mime)) {
      ctx.req.resume();
      throw new ApiError(415, 'unsupported_media_type', `For ${purpose}, upload ${allowed.join(', ')}`);
    }
    const declared = Number(ctx.req.headers['content-length']);
    if (!Number.isFinite(declared) || declared <= 0) {
      ctx.req.resume();
      throw new ApiError(411, 'length_required', 'Content-Length is required');
    }
    if (declared > LIMITS[purpose]) {
      ctx.req.resume();
      throw new ApiError(413, 'payload_too_large', `Maximum size for ${purpose} is ${LIMITS[purpose] / 1024 / 1024} MB`);
    }

    let conversationId = null;
    let circleId = null;
    if (purpose === 'message') {
      conversationId = ctx.query.get('conversationId');
      const m = conversationId && memberOf(db, conversationId, ctx.auth.accountId);
      if (!m || m.state !== 'active') {
        ctx.req.resume();
        throw notFound('Conversation not found');
      }
    }
    if (purpose === 'circle') {
      circleId = ctx.query.get('circleId');
      if (!circleId || !isCircleMember(db, circleId, ctx.auth.accountId)) {
        ctx.req.resume();
        throw notFound('Circle not found');
      }
    }

    const id = randomId();
    const tmp = path.join(config.mediaDir, `${id}.part`);
    const hash = crypto.createHash('sha256');
    let size = 0;
    let head = Buffer.alloc(0);
    const meter = new Transform({
      transform(chunk, _enc, cb) {
        size += chunk.length;
        if (size > LIMITS[purpose] || size > declared) return cb(new ApiError(413, 'payload_too_large', 'Upload larger than declared'));
        if (head.length < 16) head = Buffer.concat([head, chunk.subarray(0, 16 - head.length)]);
        hash.update(chunk);
        cb(null, chunk);
      },
    });
    try {
      await pipeline(ctx.req, meter, fs.createWriteStream(tmp, { mode: 0o600 }));
      if (size !== declared) throw badRequest('incomplete_upload', 'Upload ended early');
      if (!sniffMatches(mime, head)) throw new ApiError(415, 'content_mismatch', 'File contents do not match its type');
      fs.renameSync(tmp, path.join(config.mediaDir, id));
    } catch (e) {
      fs.rm(tmp, { force: true }, () => {});
      throw e;
    }
    const sha256 = hash.digest('hex');
    db.run(
      'INSERT INTO media (id, owner_id, purpose, conversation_id, circle_id, mime, size, sha256, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      id, ctx.auth.accountId, purpose, conversationId, circleId, mime, size, sha256, ctx.now,
    );
    return { status: 201, body: { media: { id, purpose, mime, size, sha256 } } };
  }, { raw: true, rate: { key: 'upload', limit: 120, windowMs: 3_600_000, by: 'account' } });

  router.get('/v1/media/:id', async (ctx) => {
    const media = db.one('SELECT * FROM media WHERE id = ?', ctx.params.id);
    if (!media || !canAccessMedia(db, ctx.auth.accountId, media, ctx.now)) throw notFound('Media not found');
    const file = path.join(config.mediaDir, media.id);
    if (!fs.existsSync(file)) throw notFound('Media not found');
    const inline = media.mime.startsWith('image/') || media.mime.startsWith('video/');
    ctx.res.writeHead(200, {
      'Content-Type': media.mime,
      'Content-Length': media.size,
      'Cache-Control': 'private, max-age=3600',
      'X-Content-Type-Options': 'nosniff',
      'Content-Security-Policy': "default-src 'none'; sandbox",
      'Content-Disposition': inline ? 'inline' : 'attachment',
      ETag: `"${media.sha256}"`,
    });
    await pipeline(fs.createReadStream(file), ctx.res);
    return { __streamed: true };
  });
}
