// Profiles, privacy settings, interests, usernames and audience lists.
import { accountSummary, usernameAvailability } from '../auth/routes.js';
import { usernameSkeleton } from '../lib/usernames.js';
import { normalizeEpistoId, randomId } from '../lib/security.js';
import { badRequest, conflict, notFound } from '../lib/errors.js';
import { str, bool, oneOf, idList, strList, httpsUrl } from '../lib/validate.js';
import {
  profileAccess, areConnected, sharedInterests, isBlockedEither, privacyOf, publicAccount, accountsById, audienceAllows,
} from './graph.js';

const USERNAME_COOLDOWN_MS = 14 * 86_400_000;
const USERNAME_HOLD_MS = 14 * 86_400_000;

export const INTEREST_CATALOG = [
  'Literature', 'Music', 'Technology', 'Art', 'Photography', 'Film', 'Gaming', 'Education',
  'Science', 'Travel', 'Writing', 'Design', 'Sports', 'Food', 'Nature', 'Fashion', 'Languages', 'Wellbeing',
];

export function normalizeInterest(raw) {
  const s = String(raw).trim().replace(/\s+/g, ' ');
  const known = INTEREST_CATALOG.find((c) => c.toLowerCase() === s.toLowerCase());
  return known || s.slice(0, 32);
}

function privacyDto(p) {
  return {
    profileVisibility: p.profile_visibility,
    searchable: !!p.searchable,
    discoverable: !!p.discoverable,
    dmPolicy: p.dm_policy,
    connectionRequests: p.connection_requests,
    showOnline: !!p.show_online,
    readReceipts: !!p.read_receipts,
  };
}

export function relationship(db, viewerId, otherId) {
  if (viewerId === otherId) return 'self';
  if (db.one('SELECT 1 FROM blocks WHERE blocker_id = ? AND blocked_id = ?', viewerId, otherId)) return 'blocked';
  if (areConnected(db, viewerId, otherId)) return 'connected';
  if (db.one('SELECT 1 FROM connection_requests WHERE from_id = ? AND to_id = ?', viewerId, otherId)) return 'request_sent';
  if (db.one('SELECT 1 FROM connection_requests WHERE from_id = ? AND to_id = ?', otherId, viewerId)) return 'request_received';
  return 'none';
}

export function profileView(db, viewerId, accountId, now) {
  const access = profileAccess(db, viewerId, accountId);
  if (!access) return null;
  const a = db.one('SELECT * FROM accounts WHERE id = ?', accountId);
  if (!a) return null;
  const base = {
    ...publicAccount(a),
    relationship: relationship(db, viewerId, accountId),
    following: !!db.one('SELECT 1 FROM follows WHERE follower_id = ? AND followee_id = ?', viewerId, accountId),
    access,
  };
  if (access === 'limited') return base;
  const note = db.one(
    `SELECT * FROM notes WHERE owner_id = ? AND pinned = 1 AND deleted_at IS NULL AND (expires_at IS NULL OR expires_at > ?)
     ORDER BY created_at DESC LIMIT 1`,
    accountId, now,
  );
  const pinnedNote = note && audienceAllows(db, { viewerId, ownerId: accountId, audience: note.audience, listId: note.audience_list_id })
    ? { id: note.id, text: note.text, emoji: note.emoji, createdAt: note.created_at }
    : null;
  const interests = db.all('SELECT interest FROM interests WHERE account_id = ? ORDER BY interest', accountId).map((r) => r.interest);
  return {
    ...base,
    bio: a.bio,
    links: JSON.parse(a.links_json),
    coverMediaId: a.cover_media_id,
    interests,
    mutualInterests: viewerId === accountId ? [] : sharedInterests(db, viewerId, accountId),
    pinnedNote,
    connectionCount: db.one('SELECT COUNT(*) AS n FROM connections WHERE account_id = ?', accountId).n,
    highlights: db.all('SELECT id, title FROM highlights WHERE owner_id = ? ORDER BY created_at DESC', accountId),
  };
}

export function registerProfileRoutes(router, { db, config, hub }) {
  router.get('/v1/me', (ctx) => {
    const me = accountSummary(db, ctx.auth.accountId);
    const interests = db.all('SELECT interest FROM interests WHERE account_id = ? ORDER BY interest', ctx.auth.accountId).map((r) => r.interest);
    return { account: me, privacy: privacyDto(privacyOf(db, ctx.auth.accountId)), interests, deviceId: ctx.auth.deviceId, scope: ctx.auth.scope };
  }, { auth: 'any' });

  router.patch('/v1/me', (ctx) => {
    const b = ctx.body;
    const sets = [];
    const vals = [];
    if (b.displayName !== undefined) { sets.push('display_name = ?'); vals.push(str(b, 'displayName', { min: 1, max: 50 })); }
    if (b.bio !== undefined) { sets.push('bio = ?'); vals.push(str(b, 'bio', { max: 300, optional: true }) ?? ''); }
    if (b.links !== undefined) {
      if (!Array.isArray(b.links) || b.links.length > 5) throw badRequest('invalid_field', 'links must be up to 5 items', { field: 'links' });
      const links = b.links.map((l, i) => ({ label: str(l, 'label', { min: 1, max: 30 }), url: httpsUrl(l?.url, `links[${i}].url`) }));
      sets.push('links_json = ?'); vals.push(JSON.stringify(links));
    }
    for (const [field, col] of [['avatarMediaId', 'avatar_media_id'], ['coverMediaId', 'cover_media_id']]) {
      if (b[field] === undefined) continue;
      if (b[field] !== null) {
        const m = db.one("SELECT 1 FROM media WHERE id = ? AND owner_id = ? AND purpose = 'avatar'", b[field], ctx.auth.accountId);
        if (!m) throw badRequest('invalid_field', `${field} must be an avatar image you uploaded`, { field });
      }
      sets.push(`${col} = ?`); vals.push(b[field]);
    }
    if (sets.length) db.run(`UPDATE accounts SET ${sets.join(', ')} WHERE id = ?`, ...vals, ctx.auth.accountId);
    return { account: accountSummary(db, ctx.auth.accountId) };
  });

  router.put('/v1/me/interests', (ctx) => {
    const list = strList(ctx.body, 'interests', { max: 20, maxLen: 32, optional: false });
    const unique = [...new Set(list.map(normalizeInterest))];
    db.tx(() => {
      db.run('DELETE FROM interests WHERE account_id = ?', ctx.auth.accountId);
      for (const i of unique) db.run('INSERT INTO interests (account_id, interest) VALUES (?, ?)', ctx.auth.accountId, i);
    });
    return { interests: unique.sort() };
  });

  router.get('/v1/interests/catalog', () => ({ interests: INTEREST_CATALOG }), { auth: false });

  router.patch('/v1/me/privacy', (ctx) => {
    const b = ctx.body;
    const map = [
      ['profileVisibility', 'profile_visibility', () => oneOf(b, 'profileVisibility', ['public', 'connections'])],
      ['searchable', 'searchable', () => bool(b, 'searchable')],
      ['discoverable', 'discoverable', () => bool(b, 'discoverable')],
      ['dmPolicy', 'dm_policy', () => oneOf(b, 'dmPolicy', ['everyone', 'requests', 'connections'])],
      ['connectionRequests', 'connection_requests', () => oneOf(b, 'connectionRequests', ['everyone', 'mutual_interests', 'nobody'])],
      ['showOnline', 'show_online', () => bool(b, 'showOnline')],
      ['readReceipts', 'read_receipts', () => bool(b, 'readReceipts')],
    ];
    const sets = [];
    const vals = [];
    for (const [field, col, get] of map) {
      if (b[field] === undefined) continue;
      sets.push(`${col} = ?`);
      vals.push(get());
    }
    if (sets.length) db.run(`UPDATE privacy SET ${sets.join(', ')} WHERE account_id = ?`, ...vals, ctx.auth.accountId);
    return { privacy: privacyDto(privacyOf(db, ctx.auth.accountId)) };
  });

  router.post('/v1/me/username', (ctx) => {
    const me = db.one('SELECT * FROM accounts WHERE id = ?', ctx.auth.accountId);
    if (me.username_changed_at && ctx.now - me.username_changed_at < USERNAME_COOLDOWN_MS) {
      throw conflict('username_cooldown', 'You can change your username once every 14 days', {
        retryAt: me.username_changed_at + USERNAME_COOLDOWN_MS,
      });
    }
    const check = usernameAvailability(db, ctx.body?.username, { forAccountId: me.id, now: ctx.now });
    if (!check.available) throw conflict('username_unavailable', 'That username is not available', { reason: check.reason });
    if (check.username === me.username) return { account: accountSummary(db, me.id) };
    db.tx(() => {
      const newSkel = usernameSkeleton(check.username);
      db.run('DELETE FROM username_holds WHERE skeleton = ?', newSkel);
      db.run(
        'INSERT OR REPLACE INTO username_holds (skeleton, username, account_id, release_at) VALUES (?, ?, ?, ?)',
        me.username_skeleton, me.username, me.id, ctx.now + USERNAME_HOLD_MS,
      );
      db.run(
        'UPDATE accounts SET username = ?, username_skeleton = ?, username_changed_at = ? WHERE id = ?',
        check.username, newSkel, ctx.now, me.id,
      );
    });
    return { account: accountSummary(db, me.id) };
  }, { rate: { key: 'username-change', limit: 5, windowMs: 3_600_000, by: 'account' } });

  router.get('/v1/me/invite', (ctx) => {
    const me = db.one('SELECT username, episto_id, display_name FROM accounts WHERE id = ?', ctx.auth.accountId);
    // Only public identifiers are exposed in invitation links and QR codes.
    const url = `${config.publicUrl.replace(/\/$/, '')}/u/${me.username}`;
    return { url, deepLink: `episto://open/u/${me.username}`, username: me.username, epistoId: me.episto_id, displayName: me.display_name };
  });

  router.get('/v1/accounts/:id', (ctx) => {
    const view = profileView(db, ctx.auth.accountId, ctx.params.id, ctx.now);
    if (!view) throw notFound('Profile not found');
    return { profile: view };
  });

  router.get('/v1/accounts/by-username/:username', (ctx) => {
    const row = db.one('SELECT id FROM accounts WHERE username = ?', String(ctx.params.username).toLowerCase().replace(/^@/, ''));
    const view = row && profileView(db, ctx.auth.accountId, row.id, ctx.now);
    if (!view) throw notFound('Profile not found');
    return { profile: view };
  }, { rate: { key: 'lookup', limit: 60, windowMs: 60_000, by: 'account' } });

  router.get('/v1/accounts/by-episto-id/:eid', (ctx) => {
    const eid = normalizeEpistoId(ctx.params.eid);
    if (!eid) throw badRequest('invalid_episto_id', 'That is not a valid Episto ID');
    const row = db.one('SELECT id FROM accounts WHERE episto_id = ?', eid);
    const view = row && profileView(db, ctx.auth.accountId, row.id, ctx.now);
    if (!view) throw notFound('Profile not found');
    return { profile: view };
  }, { rate: { key: 'lookup', limit: 60, windowMs: 60_000, by: 'account' } });

  router.get('/v1/presence', (ctx) => {
    const ids = String(ctx.query.get('ids') || '').split(',').filter(Boolean).slice(0, 100);
    const out = {};
    for (const id of ids) {
      const p = privacyOf(db, id);
      const visible = p && p.show_online && areConnected(db, ctx.auth.accountId, id) && !isBlockedEither(db, ctx.auth.accountId, id);
      out[id] = visible ? hub.isOnline(id) : null;
    }
    return { presence: out };
  });

  // ── Audience lists (Close Friends + custom) ───────────────────────────
  router.get('/v1/lists', (ctx) => {
    const lists = db.all('SELECT id, kind, name FROM audience_lists WHERE owner_id = ? ORDER BY kind, name', ctx.auth.accountId);
    return {
      lists: lists.map((l) => {
        const members = db.all('SELECT member_id FROM audience_list_members WHERE list_id = ?', l.id).map((r) => r.member_id);
        return { ...l, members: [...accountsById(db, members).values()] };
      }),
    };
  });

  router.post('/v1/lists', (ctx) => {
    const name = str(ctx.body, 'name', { min: 1, max: 40 });
    const count = db.one("SELECT COUNT(*) AS n FROM audience_lists WHERE owner_id = ? AND kind = 'custom'", ctx.auth.accountId).n;
    if (count >= 20) throw conflict('limit_reached', 'You can have up to 20 custom lists');
    const id = randomId();
    db.run("INSERT INTO audience_lists (id, owner_id, kind, name, created_at) VALUES (?, ?, 'custom', ?, ?)", id, ctx.auth.accountId, name, ctx.now);
    return { status: 201, body: { list: { id, kind: 'custom', name, members: [] } } };
  });

  router.put('/v1/lists/:id/members', (ctx) => {
    const list = db.one('SELECT * FROM audience_lists WHERE id = ? AND owner_id = ?', ctx.params.id, ctx.auth.accountId);
    if (!list) throw notFound();
    const ids = idList(ctx.body, 'accountIds', { max: 500 });
    // Close Friends and lists may only contain your connections.
    const valid = ids.filter((id) => areConnected(db, ctx.auth.accountId, id));
    db.tx(() => {
      db.run('DELETE FROM audience_list_members WHERE list_id = ?', list.id);
      for (const id of valid) db.run('INSERT INTO audience_list_members (list_id, member_id) VALUES (?, ?)', list.id, id);
    });
    return { list: { id: list.id, kind: list.kind, name: list.name, members: [...accountsById(db, valid).values()] }, skipped: ids.length - valid.length };
  });

  router.delete('/v1/lists/:id', (ctx) => {
    const r = db.run("DELETE FROM audience_lists WHERE id = ? AND owner_id = ? AND kind = 'custom'", ctx.params.id, ctx.auth.accountId);
    if (!r.changes) throw notFound();
    return { ok: true };
  });
}
