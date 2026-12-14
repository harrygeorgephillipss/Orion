// Media blobs. Message attachments are opaque bytes to the server
// (application/octet-stream): encrypted on the device once the MLS client
// ships; until then, in the development envelope, they are plain files the
// server could read (the app says so). The server stores and serves them to
// conversation members only. Story, avatar and Circle media are not E2EE and
// are served only to people the corresponding audience rules allow.
// Storage is platform-specific (deps.media: files on Node, SQLite rows on
// Cloudflare); everything here is shared.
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

export function registerMediaRoutes(router, { db, config, media: store }) {
  router.post('/v1/media', async (ctx) => {
    const purpose = ctx.query.get('purpose');
    const refuse = (err) => {
      store.reject(ctx);
      throw err;
    };
    if (!LIMITS[purpose]) refuse(badRequest('invalid_field', 'purpose must be message, story, avatar or circle', { field: 'purpose' }));
    const limit = Math.min(LIMITS[purpose], config.maxUploadBytes || Infinity);
    const mime = String(ctx.header('content-type') || '').split(';')[0].trim().toLowerCase();
    const allowed = purpose === 'message' ? ['application/octet-stream'] : PUBLIC_TYPES[purpose];
    if (!allowed.includes(mime)) refuse(new ApiError(415, 'unsupported_media_type', `For ${purpose}, upload ${allowed.join(', ')}`));
    const declared = Number(ctx.header('content-length'));
    if (!Number.isFinite(declared) || declared <= 0) refuse(new ApiError(411, 'length_required', 'Content-Length is required'));
    if (declared > limit) refuse(new ApiError(413, 'payload_too_large', `Maximum size for ${purpose} is ${Math.floor(limit / 1024 / 1024)} MB`));

    let conversationId = null;
    let circleId = null;
    if (purpose === 'message') {
      conversationId = ctx.query.get('conversationId');
      const m = conversationId && memberOf(db, conversationId, ctx.auth.accountId);
      if (!m || m.state !== 'active') refuse(notFound('Conversation not found'));
    }
    if (purpose === 'circle') {
      circleId = ctx.query.get('circleId');
      if (!circleId || !isCircleMember(db, circleId, ctx.auth.accountId)) refuse(notFound('Circle not found'));
    }

    // View once: the server lets each other member download it one time.
    const once = purpose === 'message' && ctx.query.get('once') === '1';
    const id = randomId();
    const { size, sha256 } = await store.save(ctx, id, {
      limit,
      declared,
      check: (head) => {
        if (!sniffMatches(mime, Buffer.from(head))) throw new ApiError(415, 'content_mismatch', 'File contents do not match its type');
      },
    });
    db.run(
      'INSERT INTO media (id, owner_id, purpose, conversation_id, circle_id, mime, size, sha256, created_at, once) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      id, ctx.auth.accountId, purpose, conversationId, circleId, mime, size, sha256, ctx.now, once ? 1 : 0,
    );
    return { status: 201, body: { media: { id, purpose, mime, size, sha256, once } } };
  }, { raw: true, rate: { key: 'upload', limit: 120, windowMs: 3_600_000, by: 'account' } });

  router.get('/v1/media/:id', async (ctx) => {
    const media = db.one('SELECT * FROM media WHERE id = ?', ctx.params.id);
    if (!media || !canAccessMedia(db, ctx.auth.accountId, media, ctx.now)) throw notFound('Media not found');
    if (!store.exists(media.id)) throw notFound('Media not found');
    if (media.once && media.owner_id !== ctx.auth.accountId) {
      const first = db.run('INSERT OR IGNORE INTO media_views (media_id, account_id, viewed_at) VALUES (?, ?, ?)', media.id, ctx.auth.accountId, ctx.now);
      if (!first.changes) throw new ApiError(410, 'view_once_used', 'This view-once file was already opened');
    }
    const inline = media.mime.startsWith('image/') || media.mime.startsWith('video/');
    return store.send(ctx, media.id, {
      'Content-Type': media.mime,
      'Content-Length': String(media.size),
      'Cache-Control': 'private, max-age=3600',
      'X-Content-Type-Options': 'nosniff',
      'Content-Security-Policy': "default-src 'none'; sandbox",
      'Content-Disposition': inline ? 'inline' : 'attachment',
      ETag: `"${media.sha256}"`,
    });
  });
}
