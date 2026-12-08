// Stories: audience rules are enforced here on every read, and expiry is
// enforced both in queries and by the retention job (jobs/retention.js).
// Story content is not end-to-end encrypted (see docs/SECURITY.md).
import { randomId } from '../lib/security.js';
import { badRequest, conflict, forbidden, notFound } from '../lib/errors.js';
import { str, oneOf, int, bool, idList, httpsUrl } from '../lib/validate.js';
import { audienceAllows, areConnected, accountsById, isBlockedEither, isCircleMember } from './graph.js';

export const STORY_DURATIONS = [6, 12, 24, 48];
const AUDIENCES = ['everyone', 'connections', 'close_friends', 'list', 'selected', 'circle'];
const TEXT_BACKGROUNDS = ['ink', 'ivory', 'copper', 'sand', 'moss', 'dusk'];
const TEXT_FONTS = ['serif', 'sans', 'mono'];

function canView(db, viewerId, s) {
  return audienceAllows(db, {
    viewerId, ownerId: s.owner_id, audience: s.audience, listId: s.audience_list_id, storyId: s.id, circleId: s.circle_id,
  });
}

export function storyDto(db, s, viewerId, now = Date.now()) {
  const extras = JSON.parse(s.extras_json);
  const isOwner = s.owner_id === viewerId;
  const view = db.one('SELECT viewed_at, reaction FROM story_views WHERE story_id = ? AND viewer_id = ?', s.id, viewerId);
  let poll = null;
  if (extras.poll) {
    const vote = db.one('SELECT option_index FROM story_poll_votes WHERE story_id = ? AND voter_id = ?', s.id, viewerId);
    poll = { question: extras.poll.question, options: extras.poll.options, myVote: vote?.option_index ?? null };
    if (isOwner || vote) {
      const counts = extras.poll.options.map(() => 0);
      for (const r of db.all('SELECT option_index, COUNT(*) AS n FROM story_poll_votes WHERE story_id = ? GROUP BY option_index', s.id)) counts[r.option_index] = r.n;
      poll.counts = counts;
    }
  }
  return {
    id: s.id,
    ownerId: s.owner_id,
    kind: s.kind,
    mediaId: s.media_id,
    text: s.text,
    style: JSON.parse(s.style_json),
    caption: s.caption,
    mentions: extras.mentions ?? [],
    links: extras.links ?? [],
    question: extras.question ?? null,
    poll,
    // Viewers learn only whether it was shared with Close Friends; owners see the full audience.
    audience: isOwner ? s.audience : s.audience === 'close_friends' ? 'close_friends' : 'shared',
    circleId: s.circle_id,
    allowReplies: !!s.allow_replies,
    allowReshare: !!s.allow_reshare,
    createdAt: s.created_at,
    expiresAt: s.expires_at,
    expired: s.expires_at <= now,
    viewed: !!view,
    myReaction: view?.reaction ?? null,
    ...(isOwner ? {
      viewCount: db.one('SELECT COUNT(*) AS n FROM story_views WHERE story_id = ?', s.id).n,
      keepInArchive: !!s.keep_in_archive,
    } : {}),
  };
}

function getViewable(db, id, viewerId, now, { allowArchived = false } = {}) {
  const s = db.one('SELECT * FROM stories WHERE id = ?', id);
  if (!s || s.deleted_at) throw notFound('Story not found');
  const inHighlight = !!db.one('SELECT 1 FROM highlight_items WHERE story_id = ?', s.id);
  const live = s.expires_at > now;
  const ownerArchive = s.owner_id === viewerId && s.keep_in_archive;
  if (!live && !(allowArchived && (inHighlight || ownerArchive))) throw notFound('Story not found');
  if (!canView(db, viewerId, s)) throw notFound('Story not found');
  return s;
}

export function registerStoryRoutes(router, { db, hub }) {
  router.post('/v1/stories', (ctx) => {
    const me = ctx.auth.accountId;
    const b = ctx.body;
    const kind = oneOf(b, 'kind', ['photo', 'video', 'text']);
    let mediaId = null;
    let text = null;
    let style = {};
    if (kind === 'text') {
      text = str(b, 'text', { min: 1, max: 500 });
      style = {
        background: oneOf(b.style ?? {}, 'background', TEXT_BACKGROUNDS, { optional: true, fallback: 'ink' }),
        font: oneOf(b.style ?? {}, 'font', TEXT_FONTS, { optional: true, fallback: 'serif' }),
      };
    } else {
      mediaId = str(b, 'mediaId', { max: 64 });
      const m = db.one("SELECT mime FROM media WHERE id = ? AND owner_id = ? AND purpose = 'story'", mediaId, me);
      if (!m) throw badRequest('invalid_field', 'mediaId must be a Story upload of yours', { field: 'mediaId' });
      if (kind === 'photo' && !m.mime.startsWith('image/')) throw badRequest('invalid_field', 'Photo stories need an image');
      if (kind === 'video' && !m.mime.startsWith('video/')) throw badRequest('invalid_field', 'Video stories need a video');
    }
    const caption = str(b, 'caption', { optional: true, max: 300 });
    const audience = oneOf(b, 'audience', AUDIENCES, { optional: true, fallback: 'connections' });
    const durationHours = int(b, 'durationHours', { optional: true }) ?? 24;
    if (!STORY_DURATIONS.includes(durationHours)) throw badRequest('invalid_field', 'durationHours must be 6, 12, 24 or 48', { field: 'durationHours' });

    let listId = null;
    let circleId = null;
    let selected = [];
    if (audience === 'list') {
      listId = str(b, 'listId', { max: 64 });
      if (!db.one('SELECT 1 FROM audience_lists WHERE id = ? AND owner_id = ?', listId, me)) throw badRequest('invalid_field', 'Unknown list', { field: 'listId' });
    } else if (audience === 'selected') {
      selected = idList(b, 'selectedIds', { max: 100 }).filter((id) => areConnected(db, me, id));
      if (!selected.length) throw badRequest('invalid_field', 'Choose at least one connection', { field: 'selectedIds' });
    } else if (audience === 'circle') {
      circleId = str(b, 'circleId', { max: 64 });
      if (!isCircleMember(db, circleId, me)) throw badRequest('invalid_field', 'You are not in that Circle', { field: 'circleId' });
    }

    const extras = {};
    const mentions = idList(b, 'mentions', { max: 10, optional: true }).filter((id) => db.one('SELECT 1 FROM accounts WHERE id = ?', id) && !isBlockedEither(db, me, id));
    if (mentions.length) extras.mentions = mentions;
    if (b.links !== undefined) {
      if (!Array.isArray(b.links) || b.links.length > 1) throw badRequest('invalid_field', 'Stories can carry one link', { field: 'links' });
      extras.links = b.links.map((l) => ({ url: httpsUrl(l?.url, 'links.url'), label: str(l, 'label', { optional: true, max: 40 }) }));
    }
    if (b.poll) {
      const options = b.poll.options;
      if (!Array.isArray(options) || options.length < 2 || options.length > 4) throw badRequest('invalid_field', 'Polls need 2–4 options', { field: 'poll' });
      extras.poll = { question: str(b.poll, 'question', { min: 1, max: 100 }), options: options.map((o, i) => str({ o }, 'o', { min: 1, max: 30 }) ?? `Option ${i + 1}`) };
    }
    if (b.question) extras.question = { prompt: str(b.question, 'prompt', { min: 1, max: 100 }) };

    const id = randomId();
    db.tx(() => {
      db.run(
        `INSERT INTO stories (id, owner_id, kind, media_id, text, style_json, caption, extras_json, audience, audience_list_id, circle_id,
           allow_replies, allow_reshare, created_at, expires_at, keep_in_archive)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        id, me, kind, mediaId, text, JSON.stringify(style), caption, JSON.stringify(extras), audience, listId, circleId,
        bool(b, 'allowReplies', { fallback: true }), bool(b, 'allowReshare', { fallback: false }) && audience === 'everyone',
        ctx.now, ctx.now + durationHours * 3_600_000, bool(b, 'keepInArchive', { fallback: true }),
      );
      for (const sid of selected) db.run('INSERT INTO story_selected (story_id, account_id) VALUES (?, ?)', id, sid);
    });
    const story = db.one('SELECT * FROM stories WHERE id = ?', id);
    for (const mid of mentions) {
      if (canView(db, mid, story)) hub.emit([mid], 'story.mention', { storyId: id, by: me });
    }
    return { status: 201, body: { story: storyDto(db, story, me, ctx.now) } };
  }, { rate: { key: 'story-create', limit: 30, windowMs: 3_600_000, by: 'account' } });

  router.get('/v1/stories/feed', (ctx) => {
    const me = ctx.auth.accountId;
    const rows = db.all(
      `SELECT s.* FROM stories s
        WHERE s.deleted_at IS NULL AND s.expires_at > ? AND s.circle_id IS NULL
          AND (s.owner_id = ?
               OR s.owner_id IN (SELECT other_id FROM connections WHERE account_id = ?)
               OR s.owner_id IN (SELECT followee_id FROM follows WHERE follower_id = ?))
          AND s.owner_id NOT IN (SELECT muted_id FROM mutes WHERE account_id = ? AND stories = 1)
        ORDER BY s.created_at ASC`,
      ctx.now, me, me, me, me,
    );
    const byOwner = new Map();
    for (const s of rows) {
      if (!canView(db, me, s)) continue;
      if (!byOwner.has(s.owner_id)) byOwner.set(s.owner_id, []);
      byOwner.get(s.owner_id).push(storyDto(db, s, me, ctx.now));
    }
    const people = accountsById(db, [...byOwner.keys()]);
    const groups = [...byOwner.entries()].map(([ownerId, stories]) => ({
      owner: people.get(ownerId),
      isMe: ownerId === me,
      hasUnseen: stories.some((s) => !s.viewed),
      closeFriends: stories.some((s) => s.audience === 'close_friends'),
      latestAt: stories[stories.length - 1].createdAt,
      stories,
    }));
    groups.sort((a, b) => (b.isMe - a.isMe) || (b.hasUnseen - a.hasUnseen) || (b.latestAt - a.latestAt));
    return { groups };
  });

  router.get('/v1/circles/:id/stories', (ctx) => {
    if (!isCircleMember(db, ctx.params.id, ctx.auth.accountId)) throw notFound('Circle not found');
    const rows = db.all('SELECT * FROM stories WHERE circle_id = ? AND deleted_at IS NULL AND expires_at > ? ORDER BY created_at ASC', ctx.params.id, ctx.now);
    return { stories: rows.filter((s) => canView(db, ctx.auth.accountId, s)).map((s) => storyDto(db, s, ctx.auth.accountId, ctx.now)) };
  });

  router.get('/v1/stories/archive', (ctx) => {
    const before = Number(ctx.query.get('before')) || Number.MAX_SAFE_INTEGER;
    const rows = db.all(
      'SELECT * FROM stories WHERE owner_id = ? AND deleted_at IS NULL AND keep_in_archive = 1 AND created_at < ? ORDER BY created_at DESC LIMIT 60',
      ctx.auth.accountId, before,
    );
    return { stories: rows.map((s) => storyDto(db, s, ctx.auth.accountId, ctx.now)) };
  });

  router.get('/v1/stories/:id', (ctx) => {
    const s = getViewable(db, ctx.params.id, ctx.auth.accountId, ctx.now, { allowArchived: true });
    return { story: storyDto(db, s, ctx.auth.accountId, ctx.now) };
  });

  router.post('/v1/stories/:id/view', (ctx) => {
    const s = getViewable(db, ctx.params.id, ctx.auth.accountId, ctx.now, { allowArchived: true });
    if (s.owner_id !== ctx.auth.accountId) {
      db.run('INSERT OR IGNORE INTO story_views (story_id, viewer_id, viewed_at) VALUES (?, ?, ?)', s.id, ctx.auth.accountId, ctx.now);
    }
    return { ok: true };
  });

  router.post('/v1/stories/:id/react', (ctx) => {
    const s = getViewable(db, ctx.params.id, ctx.auth.accountId, ctx.now);
    if (s.owner_id === ctx.auth.accountId) throw badRequest('own_story', 'You cannot react to your own Story');
    const emoji = str(ctx.body, 'emoji', { min: 1, max: 16 });
    db.run(
      `INSERT INTO story_views (story_id, viewer_id, viewed_at, reaction) VALUES (?, ?, ?, ?)
       ON CONFLICT (story_id, viewer_id) DO UPDATE SET reaction = excluded.reaction`,
      s.id, ctx.auth.accountId, ctx.now, emoji,
    );
    hub.emit([s.owner_id], 'story.reaction', { storyId: s.id, accountId: ctx.auth.accountId, emoji });
    return { ok: true };
  });

  router.post('/v1/stories/:id/poll', (ctx) => {
    const s = getViewable(db, ctx.params.id, ctx.auth.accountId, ctx.now);
    const extras = JSON.parse(s.extras_json);
    if (!extras.poll) throw badRequest('no_poll', 'This Story has no poll');
    const option = int(ctx.body, 'option', { min: 0, max: extras.poll.options.length - 1 });
    if (s.owner_id === ctx.auth.accountId) throw badRequest('own_story', 'You cannot vote on your own poll');
    try {
      db.run('INSERT INTO story_poll_votes (story_id, voter_id, option_index) VALUES (?, ?, ?)', s.id, ctx.auth.accountId, option);
    } catch {
      throw conflict('already_voted', 'You already voted');
    }
    db.run('INSERT OR IGNORE INTO story_views (story_id, viewer_id, viewed_at) VALUES (?, ?, ?)', s.id, ctx.auth.accountId, ctx.now);
    return { story: storyDto(db, s, ctx.auth.accountId, ctx.now) };
  });

  // Replies are private messages: this returns the DM to send them in.
  router.post('/v1/stories/:id/reply-target', (ctx) => {
    const s = getViewable(db, ctx.params.id, ctx.auth.accountId, ctx.now);
    if (!s.allow_replies) throw forbidden('Replies are turned off for this Story', 'replies_off');
    if (s.owner_id === ctx.auth.accountId) throw badRequest('own_story', 'You cannot reply to your own Story');
    return { accountId: s.owner_id, storyId: s.id };
  });

  router.get('/v1/stories/:id/viewers', (ctx) => {
    const s = db.one('SELECT * FROM stories WHERE id = ? AND owner_id = ? AND deleted_at IS NULL', ctx.params.id, ctx.auth.accountId);
    if (!s) throw notFound('Story not found');
    const rows = db.all('SELECT viewer_id, viewed_at, reaction FROM story_views WHERE story_id = ? ORDER BY viewed_at DESC', s.id);
    const people = accountsById(db, rows.map((r) => r.viewer_id));
    return {
      viewers: rows.filter((r) => people.has(r.viewer_id)).map((r) => ({ account: people.get(r.viewer_id), viewedAt: r.viewed_at, reaction: r.reaction })),
      story: storyDto(db, s, ctx.auth.accountId, ctx.now),
    };
  });

  router.delete('/v1/stories/:id', (ctx) => {
    const r = db.run('UPDATE stories SET deleted_at = ? WHERE id = ? AND owner_id = ? AND deleted_at IS NULL', ctx.now, ctx.params.id, ctx.auth.accountId);
    if (!r.changes) throw notFound('Story not found');
    db.run('DELETE FROM highlight_items WHERE story_id = ?', ctx.params.id);
    return { ok: true };
  });

  // ── Highlights ────────────────────────────────────────────────────────
  router.post('/v1/highlights', (ctx) => {
    const title = str(ctx.body, 'title', { min: 1, max: 30 });
    const ids = idList(ctx.body, 'storyIds', { max: 100 });
    const own = ids.filter((id) => db.one('SELECT 1 FROM stories WHERE id = ? AND owner_id = ? AND deleted_at IS NULL', id, ctx.auth.accountId));
    if (!own.length) throw badRequest('invalid_field', 'Pick at least one of your Stories', { field: 'storyIds' });
    const id = randomId();
    db.tx(() => {
      db.run('INSERT INTO highlights (id, owner_id, title, created_at) VALUES (?, ?, ?, ?)', id, ctx.auth.accountId, title, ctx.now);
      own.forEach((sid, i) => db.run('INSERT INTO highlight_items (highlight_id, story_id, position) VALUES (?, ?, ?)', id, sid, i));
    });
    return { status: 201, body: { highlight: { id, title, count: own.length } } };
  });

  router.get('/v1/highlights/:id', (ctx) => {
    const h = db.one('SELECT * FROM highlights WHERE id = ?', ctx.params.id);
    if (!h || isBlockedEither(db, ctx.auth.accountId, h.owner_id)) throw notFound();
    const rows = db.all(
      'SELECT s.* FROM highlight_items i JOIN stories s ON s.id = i.story_id WHERE i.highlight_id = ? AND s.deleted_at IS NULL ORDER BY i.position',
      h.id,
    );
    // The original audience of each Story still applies inside a highlight.
    const stories = rows.filter((s) => canView(db, ctx.auth.accountId, s)).map((s) => storyDto(db, s, ctx.auth.accountId, ctx.now));
    return { highlight: { id: h.id, title: h.title, ownerId: h.owner_id }, stories };
  });

  router.delete('/v1/highlights/:id', (ctx) => {
    const r = db.run('DELETE FROM highlights WHERE id = ? AND owner_id = ?', ctx.params.id, ctx.auth.accountId);
    if (!r.changes) throw notFound();
    return { ok: true };
  });

}
