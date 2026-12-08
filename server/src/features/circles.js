// Circles: structured communities with channels, threads, announcements,
// events and polls. Every action is checked against the member's role here,
// on the server. Circle content is not end-to-end encrypted.
import { randomId, sha256b64url } from '../lib/security.js';
import { badRequest, conflict, forbidden, notFound } from '../lib/errors.js';
import { str, oneOf, int, strList } from '../lib/validate.js';
import { accountsById, isBlockedEither } from './graph.js';
import { normalizeInterest } from './profiles.js';

const RANK = { member: 1, moderator: 2, admin: 3, owner: 4 };
const SLUG_RE = /^[a-z0-9](?:[a-z0-9-]{1,38}[a-z0-9])$/;

export function circleMember(db, circleId, accountId) {
  return db.one('SELECT * FROM circle_members WHERE circle_id = ? AND account_id = ?', circleId, accountId);
}

function requireCircle(db, id, viewerId, { minRole = null } = {}) {
  const c = db.one('SELECT * FROM circles WHERE id = ? OR slug = ?', id, id);
  if (!c) throw notFound('Circle not found');
  const m = circleMember(db, c.id, viewerId);
  const active = m && m.state === 'active';
  if (c.visibility === 'private' && !active) throw notFound('Circle not found');
  if (m?.state === 'banned') throw notFound('Circle not found');
  if (minRole) {
    if (!active) throw forbidden('Join this Circle first', 'not_member');
    if (RANK[m.role] < RANK[minRole]) throw forbidden(`Only ${minRole}s and above can do that`);
  }
  return { circle: c, member: active ? m : null };
}

function circleDto(db, c, viewerId) {
  const m = circleMember(db, c.id, viewerId);
  return {
    id: c.id,
    slug: c.slug,
    name: c.name,
    description: c.description,
    visibility: c.visibility,
    avatarMediaId: c.avatar_media_id,
    interests: JSON.parse(c.interests_json),
    createdAt: c.created_at,
    memberCount: db.one("SELECT COUNT(*) AS n FROM circle_members WHERE circle_id = ? AND state = 'active'", c.id).n,
    me: m ? { role: m.role, state: m.state } : null,
    channels: m?.state === 'active' || c.visibility === 'public'
      ? db.all('SELECT id, name, kind, position FROM circle_channels WHERE circle_id = ? ORDER BY position, created_at', c.id)
      : [],
  };
}

function postDto(db, p, viewerId) {
  const reactions = db.all('SELECT emoji, COUNT(*) AS n, SUM(account_id = ?) AS mine FROM circle_reactions WHERE post_id = ? GROUP BY emoji', viewerId, p.id);
  return {
    id: p.id,
    circleId: p.circle_id,
    channelId: p.channel_id,
    authorId: p.author_id,
    parentId: p.parent_id,
    body: p.deleted_at ? null : p.body,
    mediaId: p.deleted_at ? null : p.media_id,
    pinned: !!p.pinned,
    deleted: !!p.deleted_at,
    createdAt: p.created_at,
    editedAt: p.edited_at,
    replyCount: p.parent_id ? 0 : db.one('SELECT COUNT(*) AS n FROM circle_posts WHERE parent_id = ? AND deleted_at IS NULL', p.id).n,
    reactions: reactions.map((r) => ({ emoji: r.emoji, count: r.n, mine: !!r.mine })),
  };
}

/** Joins (or re-joins) a Circle. Caller holds a transaction. */
export function joinCircleInternal(db, circleId, accountId, now, state = 'active') {
  const existing = circleMember(db, circleId, accountId);
  if (existing?.state === 'banned') throw forbidden('You cannot join this Circle', 'banned');
  if (existing?.state === 'active') return existing;
  db.run(
    `INSERT INTO circle_members (circle_id, account_id, role, state, joined_at) VALUES (?, ?, 'member', ?, ?)
     ON CONFLICT (circle_id, account_id) DO UPDATE SET state = excluded.state, joined_at = excluded.joined_at`,
    circleId, accountId, state, now,
  );
  return circleMember(db, circleId, accountId);
}

export function registerCircleRoutes(router, { db, hub, config }) {
  const activeMemberIds = (circleId) => db.all("SELECT account_id FROM circle_members WHERE circle_id = ? AND state = 'active'", circleId).map((r) => r.account_id);

  router.post('/v1/circles', (ctx) => {
    const name = str(ctx.body, 'name', { min: 2, max: 60 });
    const description = str(ctx.body, 'description', { optional: true, max: 1000 }) ?? '';
    const visibility = oneOf(ctx.body, 'visibility', ['public', 'private'], { optional: true, fallback: 'public' });
    const interests = [...new Set(strList(ctx.body, 'interests', { max: 5, maxLen: 32 }).map(normalizeInterest))];
    let slug = (ctx.body.slug ? String(ctx.body.slug) : name).toLowerCase().normalize('NFKD').replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 40);
    if (!SLUG_RE.test(slug)) throw badRequest('invalid_field', 'Choose a link name of 3–40 letters, numbers or dashes', { field: 'slug' });
    if (db.one('SELECT 1 FROM circles WHERE slug = ?', slug)) {
      if (ctx.body.slug) throw conflict('slug_taken', 'That Circle link is taken');
      slug = `${slug.slice(0, 33)}-${randomId(3).toLowerCase().replace(/[^a-z0-9]/g, 'x')}`;
    }
    const owned = db.one("SELECT COUNT(*) AS n FROM circle_members WHERE account_id = ? AND role = 'owner'", ctx.auth.accountId).n;
    if (owned >= 10) throw conflict('limit_reached', 'You can own up to 10 Circles');
    const id = randomId();
    db.tx(() => {
      db.run(
        'INSERT INTO circles (id, slug, name, description, visibility, owner_id, interests_json, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        id, slug, name, description, visibility, ctx.auth.accountId, JSON.stringify(interests), ctx.now,
      );
      db.run("INSERT INTO circle_members (circle_id, account_id, role, state, joined_at) VALUES (?, ?, 'owner', 'active', ?)", id, ctx.auth.accountId, ctx.now);
      db.run("INSERT INTO circle_channels (id, circle_id, name, kind, position, created_at) VALUES (?, ?, 'announcements', 'announcements', 0, ?)", randomId(), id, ctx.now);
      db.run("INSERT INTO circle_channels (id, circle_id, name, kind, position, created_at) VALUES (?, ?, 'general', 'discussion', 1, ?)", randomId(), id, ctx.now);
    });
    return { status: 201, body: { circle: circleDto(db, db.one('SELECT * FROM circles WHERE id = ?', id), ctx.auth.accountId) } };
  }, { rate: { key: 'circle-create', limit: 10, windowMs: 86_400_000, by: 'account' } });

  router.get('/v1/circles', (ctx) => {
    const rows = db.all(
      "SELECT c.* FROM circles c JOIN circle_members m ON m.circle_id = c.id WHERE m.account_id = ? AND m.state = 'active' ORDER BY c.name",
      ctx.auth.accountId,
    );
    return { circles: rows.map((c) => circleDto(db, c, ctx.auth.accountId)) };
  });

  router.get('/v1/circles/:id', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId);
    return { circle: circleDto(db, circle, ctx.auth.accountId) };
  });

  router.patch('/v1/circles/:id', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'admin' });
    const b = ctx.body;
    const sets = [];
    const vals = [];
    if (b.name !== undefined) { sets.push('name = ?'); vals.push(str(b, 'name', { min: 2, max: 60 })); }
    if (b.description !== undefined) { sets.push('description = ?'); vals.push(str(b, 'description', { optional: true, max: 1000 }) ?? ''); }
    if (b.visibility !== undefined) { sets.push('visibility = ?'); vals.push(oneOf(b, 'visibility', ['public', 'private'])); }
    if (b.interests !== undefined) { sets.push('interests_json = ?'); vals.push(JSON.stringify([...new Set(strList(b, 'interests', { max: 5, maxLen: 32 }).map(normalizeInterest))])); }
    if (sets.length) db.run(`UPDATE circles SET ${sets.join(', ')} WHERE id = ?`, ...vals, circle.id);
    return { circle: circleDto(db, db.one('SELECT * FROM circles WHERE id = ?', circle.id), ctx.auth.accountId) };
  });

  router.delete('/v1/circles/:id', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'owner' });
    db.run('DELETE FROM circles WHERE id = ?', circle.id);
    return { ok: true };
  });

  // ── Membership ────────────────────────────────────────────────────────
  router.post('/v1/circles/:id/join', (ctx) => {
    const c = db.one('SELECT * FROM circles WHERE id = ? OR slug = ?', ctx.params.id, ctx.params.id);
    if (!c) throw notFound('Circle not found');
    if (isBlockedEither(db, ctx.auth.accountId, c.owner_id)) throw notFound('Circle not found');
    // Private Circles: a join request waits for a moderator (or use an invite link).
    const state = c.visibility === 'public' ? 'active' : 'pending';
    const m = db.tx(() => joinCircleInternal(db, c.id, ctx.auth.accountId, ctx.now, state));
    if (m.state === 'pending') {
      const mods = db.all("SELECT account_id FROM circle_members WHERE circle_id = ? AND state = 'active' AND role IN ('owner','admin','moderator')", c.id).map((r) => r.account_id);
      hub.emit(mods, 'circle.join_requested', { circleId: c.id, accountId: ctx.auth.accountId });
    }
    return { state: m.state };
  });

  router.post('/v1/circles/:id/leave', (ctx) => {
    const { circle, member } = requireCircle(db, ctx.params.id, ctx.auth.accountId);
    if (!member) throw notFound('Not a member');
    if (member.role === 'owner') throw conflict('owner_must_transfer', 'Transfer ownership before leaving');
    db.run('DELETE FROM circle_members WHERE circle_id = ? AND account_id = ?', circle.id, ctx.auth.accountId);
    return { ok: true };
  });

  router.get('/v1/circles/:id/members', (ctx) => {
    const { circle, member } = requireCircle(db, ctx.params.id, ctx.auth.accountId);
    const states = member && RANK[member.role] >= RANK.moderator ? ['active', 'pending', 'banned'] : ['active'];
    const rows = db.all(
      `SELECT account_id, role, state, joined_at FROM circle_members WHERE circle_id = ? AND state IN (${states.map(() => '?').join(',')})
       ORDER BY CASE role WHEN 'owner' THEN 0 WHEN 'admin' THEN 1 WHEN 'moderator' THEN 2 ELSE 3 END, joined_at LIMIT 500`,
      circle.id, ...states,
    );
    const people = accountsById(db, rows.map((r) => r.account_id));
    return { members: rows.map((r) => ({ account: people.get(r.account_id), role: r.role, state: r.state, joinedAt: r.joined_at })) };
  });

  router.post('/v1/circles/:id/members/:accountId/approve', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'moderator' });
    const r = db.run("UPDATE circle_members SET state = 'active', joined_at = ? WHERE circle_id = ? AND account_id = ? AND state = 'pending'", ctx.now, circle.id, ctx.params.accountId);
    if (!r.changes) throw notFound('No pending request');
    hub.emit([ctx.params.accountId], 'circle.joined', { circleId: circle.id });
    return { ok: true };
  });

  router.patch('/v1/circles/:id/members/:accountId', (ctx) => {
    const { circle, member } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'admin' });
    const role = oneOf(ctx.body, 'role', ['owner', 'admin', 'moderator', 'member']);
    const target = circleMember(db, circle.id, ctx.params.accountId);
    if (!target || target.state !== 'active' || target.account_id === ctx.auth.accountId) throw notFound('Member not found');
    // You may only manage people below you, and only grant roles below your own
    // (the owner may hand over ownership).
    if (RANK[target.role] >= RANK[member.role]) throw forbidden('You cannot change the role of someone at or above your level');
    if (role === 'owner' ? member.role !== 'owner' : RANK[role] >= RANK[member.role]) throw forbidden('You cannot grant that role');
    db.tx(() => {
      db.run('UPDATE circle_members SET role = ? WHERE circle_id = ? AND account_id = ?', role, circle.id, target.account_id);
      if (role === 'owner') {
        db.run("UPDATE circle_members SET role = 'admin' WHERE circle_id = ? AND account_id = ?", circle.id, ctx.auth.accountId);
        db.run('UPDATE circles SET owner_id = ? WHERE id = ?', target.account_id, circle.id);
      }
    });
    return { ok: true };
  });

  router.delete('/v1/circles/:id/members/:accountId', (ctx) => {
    const { circle, member } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'moderator' });
    const target = circleMember(db, circle.id, ctx.params.accountId);
    if (!target) throw notFound('Member not found');
    if (RANK[target.role] >= RANK[member.role]) throw forbidden('You cannot remove someone at or above your level');
    db.run('DELETE FROM circle_members WHERE circle_id = ? AND account_id = ?', circle.id, target.account_id);
    return { ok: true };
  });

  router.post('/v1/circles/:id/bans/:accountId', (ctx) => {
    const { circle, member } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'moderator' });
    const target = circleMember(db, circle.id, ctx.params.accountId);
    if (target && RANK[target.role] >= RANK[member.role]) throw forbidden('You cannot ban someone at or above your level');
    if (!db.one('SELECT 1 FROM accounts WHERE id = ?', ctx.params.accountId)) throw notFound('Account not found');
    db.run(
      `INSERT INTO circle_members (circle_id, account_id, role, state, joined_at) VALUES (?, ?, 'member', 'banned', ?)
       ON CONFLICT (circle_id, account_id) DO UPDATE SET state = 'banned', role = 'member'`,
      circle.id, ctx.params.accountId, ctx.now,
    );
    return { ok: true };
  });

  router.delete('/v1/circles/:id/bans/:accountId', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'moderator' });
    db.run("DELETE FROM circle_members WHERE circle_id = ? AND account_id = ? AND state = 'banned'", circle.id, ctx.params.accountId);
    return { ok: true };
  });

  router.post('/v1/circles/:id/invites', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'admin' });
    const hours = int(ctx.body, 'expiresInHours', { min: 1, max: 720, optional: true }) ?? 168;
    const maxUses = int(ctx.body, 'maxUses', { min: 1, max: 5000, optional: true });
    const token = randomId(18);
    const hash = sha256b64url(token);
    db.run(
      "INSERT INTO invites (token_hash, target_type, target_id, created_by, created_at, expires_at, max_uses) VALUES (?, 'circle', ?, ?, ?, ?, ?)",
      hash, circle.id, ctx.auth.accountId, ctx.now, ctx.now + hours * 3_600_000, maxUses,
    );
    return { status: 201, body: { inviteId: hash, token, url: `${config.publicUrl.replace(/\/$/, '')}/join/${token}`, expiresAt: ctx.now + hours * 3_600_000 } };
  });

  // ── Channels & posts ──────────────────────────────────────────────────
  router.post('/v1/circles/:id/channels', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'admin' });
    const name = str(ctx.body, 'name', { min: 1, max: 30 }).toLowerCase().replace(/\s+/g, '-');
    const kind = oneOf(ctx.body, 'kind', ['discussion', 'announcements'], { optional: true, fallback: 'discussion' });
    if (db.one('SELECT COUNT(*) AS n FROM circle_channels WHERE circle_id = ?', circle.id).n >= 50) throw conflict('limit_reached', 'Up to 50 channels');
    const id = randomId();
    const pos = db.one('SELECT COALESCE(MAX(position), 0) + 1 AS p FROM circle_channels WHERE circle_id = ?', circle.id).p;
    db.run('INSERT INTO circle_channels (id, circle_id, name, kind, position, created_at) VALUES (?, ?, ?, ?, ?, ?)', id, circle.id, name, kind, pos, ctx.now);
    return { status: 201, body: { channel: { id, name, kind, position: pos } } };
  });

  router.delete('/v1/circles/:id/channels/:channelId', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'admin' });
    const r = db.run('DELETE FROM circle_channels WHERE id = ? AND circle_id = ?', ctx.params.channelId, circle.id);
    if (!r.changes) throw notFound('Channel not found');
    return { ok: true };
  });

  router.post('/v1/circles/:id/channels/:channelId/posts', (ctx) => {
    const { circle, member } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'member' });
    const channel = db.one('SELECT * FROM circle_channels WHERE id = ? AND circle_id = ?', ctx.params.channelId, circle.id);
    if (!channel) throw notFound('Channel not found');
    const parentId = ctx.body.parentId ? str(ctx.body, 'parentId', { max: 64 }) : null;
    if (parentId) {
      const parent = db.one('SELECT * FROM circle_posts WHERE id = ? AND channel_id = ? AND parent_id IS NULL AND deleted_at IS NULL', parentId, channel.id);
      if (!parent) throw notFound('Thread not found');
    } else if (channel.kind === 'announcements' && RANK[member.role] < RANK.moderator) {
      throw forbidden('Only moderators can post announcements', 'announcement_only');
    }
    const body = str(ctx.body, 'body', { min: 1, max: 4000 });
    let mediaId = null;
    if (ctx.body.mediaId) {
      mediaId = str(ctx.body, 'mediaId', { max: 64 });
      if (!db.one("SELECT 1 FROM media WHERE id = ? AND owner_id = ? AND purpose = 'circle' AND circle_id = ?", mediaId, ctx.auth.accountId, circle.id)) {
        throw badRequest('invalid_field', 'mediaId must be an upload for this Circle', { field: 'mediaId' });
      }
    }
    const id = randomId();
    db.run(
      'INSERT INTO circle_posts (id, circle_id, channel_id, author_id, parent_id, body, media_id, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      id, circle.id, channel.id, ctx.auth.accountId, parentId, body, mediaId, ctx.now,
    );
    const post = postDto(db, db.one('SELECT * FROM circle_posts WHERE id = ?', id), ctx.auth.accountId);
    hub.emit(activeMemberIds(circle.id), 'circle.post', { circleId: circle.id, channelId: channel.id, postId: id, parentId });
    return { status: 201, body: { post } };
  }, { rate: { key: 'circle-post', limit: 60, windowMs: 60_000, by: 'account' } });

  router.get('/v1/circles/:id/channels/:channelId/posts', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId);
    const channel = db.one('SELECT * FROM circle_channels WHERE id = ? AND circle_id = ?', ctx.params.channelId, circle.id);
    if (!channel) throw notFound('Channel not found');
    const before = Number(ctx.query.get('before')) || Number.MAX_SAFE_INTEGER;
    const rows = db.all(
      'SELECT * FROM circle_posts WHERE channel_id = ? AND parent_id IS NULL AND created_at < ? ORDER BY pinned DESC, created_at DESC LIMIT 50',
      channel.id, before,
    );
    const authors = accountsById(db, rows.map((r) => r.author_id).filter(Boolean));
    return { posts: rows.map((p) => ({ ...postDto(db, p, ctx.auth.accountId), author: authors.get(p.author_id) ?? null })) };
  });

  const loadPost = (ctx) => {
    const p = db.one('SELECT * FROM circle_posts WHERE id = ?', ctx.params.postId);
    if (!p) throw notFound('Post not found');
    const { circle, member } = requireCircle(db, p.circle_id, ctx.auth.accountId);
    return { p, circle, member };
  };

  router.get('/v1/circle-posts/:postId/replies', (ctx) => {
    const { p } = loadPost(ctx);
    const rows = db.all('SELECT * FROM circle_posts WHERE parent_id = ? ORDER BY created_at ASC LIMIT 500', p.id);
    const authors = accountsById(db, rows.map((r) => r.author_id).filter(Boolean));
    return { replies: rows.map((r) => ({ ...postDto(db, r, ctx.auth.accountId), author: authors.get(r.author_id) ?? null })) };
  });

  router.patch('/v1/circle-posts/:postId', (ctx) => {
    const { p } = loadPost(ctx);
    if (p.author_id !== ctx.auth.accountId || p.deleted_at) throw forbidden('You can only edit your own posts');
    db.run('UPDATE circle_posts SET body = ?, edited_at = ? WHERE id = ?', str(ctx.body, 'body', { min: 1, max: 4000 }), ctx.now, p.id);
    return { post: postDto(db, db.one('SELECT * FROM circle_posts WHERE id = ?', p.id), ctx.auth.accountId) };
  });

  router.delete('/v1/circle-posts/:postId', (ctx) => {
    const { p, member } = loadPost(ctx);
    const own = p.author_id === ctx.auth.accountId;
    if (!own && !(member && RANK[member.role] >= RANK.moderator)) throw forbidden('Only the author or a moderator can delete this');
    db.run('UPDATE circle_posts SET deleted_at = ?, deleted_by = ?, pinned = 0 WHERE id = ?', ctx.now, ctx.auth.accountId, p.id);
    return { ok: true };
  });

  router.post('/v1/circle-posts/:postId/pin', (ctx) => {
    const { p, member } = loadPost(ctx);
    if (!member || RANK[member.role] < RANK.moderator) throw forbidden('Only moderators can pin posts');
    const pinned = ctx.body?.pinned !== false;
    db.run('UPDATE circle_posts SET pinned = ? WHERE id = ? AND deleted_at IS NULL', pinned, p.id);
    return { pinned };
  });

  router.post('/v1/circle-posts/:postId/reactions', (ctx) => {
    const { p, member } = loadPost(ctx);
    if (!member) throw forbidden('Join this Circle to react', 'not_member');
    const emoji = str(ctx.body, 'emoji', { min: 1, max: 16 });
    if (db.one('SELECT COUNT(DISTINCT emoji) AS n FROM circle_reactions WHERE post_id = ? AND account_id = ?', p.id, ctx.auth.accountId).n >= 5) {
      throw conflict('limit_reached', 'Up to 5 reactions per post');
    }
    db.run('INSERT OR IGNORE INTO circle_reactions (post_id, account_id, emoji) VALUES (?, ?, ?)', p.id, ctx.auth.accountId, emoji);
    return { post: postDto(db, p, ctx.auth.accountId) };
  });

  router.delete('/v1/circle-posts/:postId/reactions/:emoji', (ctx) => {
    const { p } = loadPost(ctx);
    db.run('DELETE FROM circle_reactions WHERE post_id = ? AND account_id = ? AND emoji = ?', p.id, ctx.auth.accountId, ctx.params.emoji);
    return { post: postDto(db, p, ctx.auth.accountId) };
  });

  // ── Events & polls ────────────────────────────────────────────────────
  router.post('/v1/circles/:id/events', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'moderator' });
    const title = str(ctx.body, 'title', { min: 1, max: 100 });
    const description = str(ctx.body, 'description', { optional: true, max: 2000 }) ?? '';
    const startsAt = int(ctx.body, 'startsAt', { min: ctx.now - 3_600_000 });
    const endsAt = int(ctx.body, 'endsAt', { min: startsAt, optional: true });
    const id = randomId();
    db.run(
      'INSERT INTO circle_events (id, circle_id, title, description, starts_at, ends_at, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      id, circle.id, title, description, startsAt, endsAt, ctx.auth.accountId, ctx.now,
    );
    hub.emit(activeMemberIds(circle.id), 'circle.event', { circleId: circle.id, eventId: id });
    return { status: 201, body: { event: { id, title, description, startsAt, endsAt } } };
  });

  router.get('/v1/circles/:id/events', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId);
    const rows = db.all('SELECT * FROM circle_events WHERE circle_id = ? AND COALESCE(ends_at, starts_at) > ? ORDER BY starts_at LIMIT 50', circle.id, ctx.now - 86_400_000);
    return { events: rows.map((e) => ({ id: e.id, title: e.title, description: e.description, startsAt: e.starts_at, endsAt: e.ends_at, createdBy: e.created_by })) };
  });

  router.post('/v1/circles/:id/polls', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId, { minRole: 'member' });
    const question = str(ctx.body, 'question', { min: 1, max: 200 });
    const options = strList(ctx.body, 'options', { max: 10, maxLen: 80, optional: false });
    if (options.length < 2) throw badRequest('invalid_field', 'Polls need at least 2 options', { field: 'options' });
    const closesAt = int(ctx.body, 'closesAt', { min: ctx.now, optional: true });
    const id = randomId();
    db.run('INSERT INTO circle_polls (id, circle_id, question, options_json, closes_at, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)', id, circle.id, question, JSON.stringify(options), closesAt, ctx.auth.accountId, ctx.now);
    return { status: 201, body: { poll: { id, question, options, closesAt, counts: options.map(() => 0), myVote: null } } };
  });

  const pollDto = (poll, viewerId) => {
    const options = JSON.parse(poll.options_json);
    const counts = options.map(() => 0);
    for (const r of db.all('SELECT option_index, COUNT(*) AS n FROM circle_poll_votes WHERE poll_id = ? GROUP BY option_index', poll.id)) counts[r.option_index] = r.n;
    const mine = db.one('SELECT option_index FROM circle_poll_votes WHERE poll_id = ? AND account_id = ?', poll.id, viewerId);
    return { id: poll.id, question: poll.question, options, closesAt: poll.closes_at, counts, myVote: mine?.option_index ?? null };
  };

  router.get('/v1/circles/:id/polls', (ctx) => {
    const { circle } = requireCircle(db, ctx.params.id, ctx.auth.accountId);
    return { polls: db.all('SELECT * FROM circle_polls WHERE circle_id = ? ORDER BY created_at DESC LIMIT 50', circle.id).map((p) => pollDto(p, ctx.auth.accountId)) };
  });

  router.post('/v1/circle-polls/:pollId/vote', (ctx) => {
    const poll = db.one('SELECT * FROM circle_polls WHERE id = ?', ctx.params.pollId);
    if (!poll) throw notFound('Poll not found');
    requireCircle(db, poll.circle_id, ctx.auth.accountId, { minRole: 'member' });
    if (poll.closes_at && poll.closes_at <= ctx.now) throw conflict('poll_closed', 'This poll has closed');
    const option = int(ctx.body, 'option', { min: 0, max: JSON.parse(poll.options_json).length - 1 });
    db.run(
      `INSERT INTO circle_poll_votes (poll_id, account_id, option_index) VALUES (?, ?, ?)
       ON CONFLICT (poll_id, account_id) DO UPDATE SET option_index = excluded.option_index`,
      poll.id, ctx.auth.accountId, option,
    );
    return { poll: pollDto(poll, ctx.auth.accountId) };
  });
}
