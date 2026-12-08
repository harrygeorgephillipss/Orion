// Invite links for groups and Circles: preview and redeem.
// Tokens are random 144-bit values; only their SHA-256 is stored.
import { sha256b64url } from '../lib/security.js';
import { conflict, forbidden, notFound } from '../lib/errors.js';
import { addMembersInternal, recipientIds, memberOf } from './conversations.js';
import { joinCircleInternal } from './circles.js';
import { isBlockedEither } from './graph.js';

function loadInvite(db, token, now) {
  const inv = db.one('SELECT * FROM invites WHERE token_hash = ?', sha256b64url(String(token)));
  if (!inv || inv.revoked_at) throw notFound('This invite link is not valid');
  if (inv.expires_at && inv.expires_at <= now) throw conflict('invite_expired', 'This invite link has expired');
  if (inv.max_uses && inv.uses >= inv.max_uses) throw conflict('invite_used_up', 'This invite link has been used up');
  return inv;
}

export function registerInviteRoutes(router, { db, hub }) {
  router.get('/v1/invites/:token', (ctx) => {
    const inv = loadInvite(db, ctx.params.token, ctx.now);
    if (inv.target_type === 'conversation') {
      const c = db.one('SELECT id, title, description FROM conversations WHERE id = ?', inv.target_id);
      const n = db.one("SELECT COUNT(*) AS n FROM conversation_members WHERE conversation_id = ? AND state = 'active'", inv.target_id).n;
      return { type: 'group', id: c.id, title: c.title, description: c.description, memberCount: n };
    }
    const c = db.one('SELECT id, slug, name, description, visibility FROM circles WHERE id = ?', inv.target_id);
    const n = db.one("SELECT COUNT(*) AS n FROM circle_members WHERE circle_id = ? AND state = 'active'", inv.target_id).n;
    return { type: 'circle', id: c.id, slug: c.slug, title: c.name, description: c.description, memberCount: n };
  }, { rate: { key: 'invite', limit: 30, windowMs: 60_000, by: 'account' } });

  router.post('/v1/invites/:token/accept', (ctx) => {
    const me = ctx.auth.accountId;
    const result = db.tx(() => {
      const inv = loadInvite(db, ctx.params.token, ctx.now);
      if (isBlockedEither(db, me, inv.created_by)) throw forbidden('You cannot use this invite', 'blocked');
      db.run('UPDATE invites SET uses = uses + 1 WHERE token_hash = ?', inv.token_hash);
      if (inv.target_type === 'conversation') {
        const conv = db.one('SELECT * FROM conversations WHERE id = ?', inv.target_id);
        const before = memberOf(db, conv.id, me);
        if (before?.state === 'removed') throw forbidden('An admin removed you from this group', 'removed');
        addMembersInternal(db, conv, inv.created_by, [me], ctx.now, { viaInvite: true });
        return { type: 'group', id: conv.id };
      }
      joinCircleInternal(db, inv.target_id, me, ctx.now, 'active');
      return { type: 'circle', id: inv.target_id };
    });
    if (result.type === 'group') {
      hub.emit(recipientIds(db, result.id), 'conversation.members_added', { conversationId: result.id, accountIds: [me], by: me, viaInvite: true });
    }
    return result;
  }, { rate: { key: 'invite', limit: 30, windowMs: 60_000, by: 'account' } });

  router.delete('/v1/invites/by-id/:inviteId', (ctx) => {
    const inv = db.one('SELECT * FROM invites WHERE token_hash = ?', ctx.params.inviteId);
    if (!inv) throw notFound();
    let allowed = inv.created_by === ctx.auth.accountId;
    if (!allowed && inv.target_type === 'conversation') {
      const m = memberOf(db, inv.target_id, ctx.auth.accountId);
      allowed = !!m && m.state === 'active' && (m.role === 'owner' || m.role === 'admin');
    }
    if (!allowed && inv.target_type === 'circle') {
      const m = db.one("SELECT role FROM circle_members WHERE circle_id = ? AND account_id = ? AND state = 'active'", inv.target_id, ctx.auth.accountId);
      allowed = !!m && (m.role === 'owner' || m.role === 'admin');
    }
    if (!allowed) throw notFound();
    db.run('UPDATE invites SET revoked_at = ? WHERE token_hash = ?', ctx.now, inv.token_hash);
    return { ok: true };
  });
}
