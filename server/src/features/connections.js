// Connections (mutual), follows (one-way, public profiles), blocks, mutes and reports.
import { randomId } from '../lib/security.js';
import { badRequest, conflict, forbidden, notFound } from '../lib/errors.js';
import { str, oneOf, bool } from '../lib/validate.js';
import { isBlockedEither, areConnected, privacyOf, sharedInterests, accountsById, publicAccount } from './graph.js';

function connect(db, a, b, now) {
  db.run('INSERT OR IGNORE INTO connections (account_id, other_id, created_at) VALUES (?, ?, ?)', a, b, now);
  db.run('INSERT OR IGNORE INTO connections (account_id, other_id, created_at) VALUES (?, ?, ?)', b, a, now);
  db.run('DELETE FROM connection_requests WHERE (from_id = ? AND to_id = ?) OR (from_id = ? AND to_id = ?)', a, b, b, a);
}

export function disconnect(db, a, b) {
  db.run('DELETE FROM connections WHERE (account_id = ? AND other_id = ?) OR (account_id = ? AND other_id = ?)', a, b, b, a);
  // Removing a connection also removes them from your audience lists.
  db.run('DELETE FROM audience_list_members WHERE member_id = ? AND list_id IN (SELECT id FROM audience_lists WHERE owner_id = ?)', b, a);
  db.run('DELETE FROM audience_list_members WHERE member_id = ? AND list_id IN (SELECT id FROM audience_lists WHERE owner_id = ?)', a, b);
}

function requireAccount(db, id) {
  const row = db.one('SELECT id, episto_id, username, display_name, avatar_media_id FROM accounts WHERE id = ?', id);
  if (!row) throw notFound('Account not found');
  return row;
}

export function registerConnectionRoutes(router, { db, hub }) {
  router.post('/v1/connections/requests', (ctx) => {
    const me = ctx.auth.accountId;
    const targetId = str(ctx.body, 'accountId', { max: 64 });
    if (targetId === me) throw badRequest('invalid_target', 'You cannot connect with yourself');
    const target = requireAccount(db, targetId);
    if (isBlockedEither(db, me, targetId)) throw notFound('Account not found');
    if (areConnected(db, me, targetId)) return { status: 'connected' };

    return db.tx(() => {
      // If they already asked us, accept instead of creating a second request.
      if (db.one('SELECT 1 FROM connection_requests WHERE from_id = ? AND to_id = ?', targetId, me)) {
        connect(db, me, targetId, ctx.now);
        hub.emit([targetId], 'connection.accepted', { account: publicAccount(db.one('SELECT * FROM accounts WHERE id = ?', me)) });
        return { status: 'connected' };
      }
      const policy = privacyOf(db, targetId).connection_requests;
      if (policy === 'nobody') throw forbidden('This person is not accepting connection requests', 'requests_closed');
      if (policy === 'mutual_interests' && sharedInterests(db, me, targetId).length === 0) {
        throw forbidden('This person only accepts requests from people with shared interests', 'requests_restricted');
      }
      const pending = db.one('SELECT COUNT(*) AS n FROM connection_requests WHERE from_id = ?', me).n;
      if (pending >= 200) throw conflict('limit_reached', 'Too many pending requests');
      db.run('INSERT OR IGNORE INTO connection_requests (from_id, to_id, created_at) VALUES (?, ?, ?)', me, targetId, ctx.now);
      hub.emit([targetId], 'connection.requested', { account: publicAccount(db.one('SELECT * FROM accounts WHERE id = ?', me)) });
      return { status: 'request_sent', account: publicAccount(target) };
    });
  }, { rate: { key: 'connect', limit: 60, windowMs: 3_600_000, by: 'account' } });

  router.get('/v1/connections/requests', (ctx) => {
    const incoming = db.all('SELECT from_id AS id, created_at FROM connection_requests WHERE to_id = ? ORDER BY created_at DESC', ctx.auth.accountId);
    const outgoing = db.all('SELECT to_id AS id, created_at FROM connection_requests WHERE from_id = ? ORDER BY created_at DESC', ctx.auth.accountId);
    const people = accountsById(db, [...incoming, ...outgoing].map((r) => r.id));
    const withInterests = (r) => ({ account: people.get(r.id), at: r.created_at, mutualInterests: sharedInterests(db, ctx.auth.accountId, r.id) });
    return { incoming: incoming.map(withInterests), outgoing: outgoing.map(withInterests) };
  });

  router.post('/v1/connections/requests/:accountId/accept', (ctx) => {
    const from = ctx.params.accountId;
    const ok = db.tx(() => {
      if (!db.one('SELECT 1 FROM connection_requests WHERE from_id = ? AND to_id = ?', from, ctx.auth.accountId)) return false;
      connect(db, ctx.auth.accountId, from, ctx.now);
      return true;
    });
    if (!ok) throw notFound('Request not found');
    hub.emit([from], 'connection.accepted', { account: publicAccount(db.one('SELECT * FROM accounts WHERE id = ?', ctx.auth.accountId)) });
    return { status: 'connected' };
  });

  router.post('/v1/connections/requests/:accountId/decline', (ctx) => {
    const r = db.run('DELETE FROM connection_requests WHERE from_id = ? AND to_id = ?', ctx.params.accountId, ctx.auth.accountId);
    if (!r.changes) throw notFound('Request not found');
    return { ok: true }; // The requester is not notified of a decline.
  });

  router.delete('/v1/connections/requests/:accountId', (ctx) => {
    const r = db.run('DELETE FROM connection_requests WHERE from_id = ? AND to_id = ?', ctx.auth.accountId, ctx.params.accountId);
    if (!r.changes) throw notFound('Request not found');
    return { ok: true };
  });

  router.get('/v1/connections', (ctx) => {
    const rows = db.all('SELECT other_id, created_at FROM connections WHERE account_id = ? ORDER BY created_at DESC', ctx.auth.accountId);
    const people = accountsById(db, rows.map((r) => r.other_id));
    return { connections: rows.map((r) => ({ account: people.get(r.other_id), since: r.created_at })) };
  });

  router.delete('/v1/connections/:accountId', (ctx) => {
    db.tx(() => disconnect(db, ctx.auth.accountId, ctx.params.accountId));
    return { ok: true };
  });

  // ── Follows: one-way, only for public profiles ────────────────────────
  router.post('/v1/follows/:accountId', (ctx) => {
    const id = ctx.params.accountId;
    if (id === ctx.auth.accountId) throw badRequest('invalid_target', 'You cannot follow yourself');
    requireAccount(db, id);
    if (isBlockedEither(db, ctx.auth.accountId, id)) throw notFound('Account not found');
    if (privacyOf(db, id).profile_visibility !== 'public') throw forbidden('This profile is private; send a connection request instead', 'private_profile');
    db.run('INSERT OR IGNORE INTO follows (follower_id, followee_id, created_at) VALUES (?, ?, ?)', ctx.auth.accountId, id, ctx.now);
    return { following: true };
  });

  router.delete('/v1/follows/:accountId', (ctx) => {
    db.run('DELETE FROM follows WHERE follower_id = ? AND followee_id = ?', ctx.auth.accountId, ctx.params.accountId);
    return { following: false };
  });

  // ── Blocks ────────────────────────────────────────────────────────────
  router.post('/v1/blocks/:accountId', (ctx) => {
    const me = ctx.auth.accountId;
    const id = ctx.params.accountId;
    if (id === me) throw badRequest('invalid_target', 'You cannot block yourself');
    requireAccount(db, id);
    db.tx(() => {
      db.run('INSERT OR IGNORE INTO blocks (blocker_id, blocked_id, created_at) VALUES (?, ?, ?)', me, id, ctx.now);
      disconnect(db, me, id);
      db.run('DELETE FROM connection_requests WHERE (from_id = ? AND to_id = ?) OR (from_id = ? AND to_id = ?)', me, id, id, me);
      db.run('DELETE FROM follows WHERE (follower_id = ? AND followee_id = ?) OR (follower_id = ? AND followee_id = ?)', me, id, id, me);
    });
    return { blocked: true };
  });

  router.delete('/v1/blocks/:accountId', (ctx) => {
    db.run('DELETE FROM blocks WHERE blocker_id = ? AND blocked_id = ?', ctx.auth.accountId, ctx.params.accountId);
    return { blocked: false };
  });

  router.get('/v1/blocks', (ctx) => {
    const rows = db.all('SELECT blocked_id FROM blocks WHERE blocker_id = ?', ctx.auth.accountId);
    return { blocked: [...accountsById(db, rows.map((r) => r.blocked_id)).values()] };
  });

  // ── Mutes (hide someone's Stories and/or Notes without telling them) ──
  router.post('/v1/mutes/:accountId', (ctx) => {
    requireAccount(db, ctx.params.accountId);
    const stories = bool(ctx.body, 'stories', { fallback: true });
    const notes = bool(ctx.body, 'notes', { fallback: true });
    db.run(
      'INSERT OR REPLACE INTO mutes (account_id, muted_id, stories, notes, created_at) VALUES (?, ?, ?, ?, ?)',
      ctx.auth.accountId, ctx.params.accountId, stories, notes, ctx.now,
    );
    return { muted: true, stories, notes };
  });

  router.delete('/v1/mutes/:accountId', (ctx) => {
    db.run('DELETE FROM mutes WHERE account_id = ? AND muted_id = ?', ctx.auth.accountId, ctx.params.accountId);
    return { muted: false };
  });

  // ── Reports ───────────────────────────────────────────────────────────
  router.post('/v1/reports', (ctx) => {
    const targetType = oneOf(ctx.body, 'targetType', ['account', 'message', 'conversation', 'story', 'note', 'circle', 'circle_post']);
    const targetId = str(ctx.body, 'targetId', { max: 64 });
    const reason = oneOf(ctx.body, 'reason', ['spam', 'harassment', 'impersonation', 'hate', 'violence', 'sexual_content', 'self_harm', 'scam', 'other']);
    // For end-to-end encrypted messages the server holds only ciphertext, so a
    // report can include content only if the reporter chooses to attach it.
    const details = str(ctx.body, 'details', { optional: true, max: 2000 }) ?? '';
    const id = randomId();
    db.run(
      'INSERT INTO reports (id, reporter_id, target_type, target_id, reason, details, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      id, ctx.auth.accountId, targetType, targetId, reason, details, ctx.now,
    );
    return { status: 201, body: { reportId: id } };
  }, { rate: { key: 'report', limit: 30, windowMs: 3_600_000, by: 'account' } });
}
