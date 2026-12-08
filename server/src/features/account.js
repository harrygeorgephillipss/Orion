// Data export and account deletion.
import { usernameSkeleton } from '../lib/usernames.js';
import { badRequest } from '../lib/errors.js';
import { deleteMediaFile } from './media.js';

const DELETED_USERNAME_HOLD_MS = 30 * 86_400_000;

export function registerAccountRoutes(router, { db, hub, config }) {
  router.get('/v1/me/export', (ctx) => {
    const id = ctx.auth.accountId;
    const a = db.one('SELECT * FROM accounts WHERE id = ?', id);
    const rows = (sql, ...p) => db.all(sql, ...p);
    return {
      exportedAt: ctx.now,
      format: 'episto-export-v1',
      note: config.allowDevPlaintext
        ? 'Message contents are not part of this export. This server also accepts the development message format, which is NOT end-to-end encrypted: messages sent that way are stored in a form the server operator can read.'
        : 'Message contents are not part of this export. The server accepts only MLS-encrypted messages and holds no keys to decrypt them.',
      account: {
        id: a.id, epistoId: a.episto_id, username: a.username, displayName: a.display_name, bio: a.bio,
        links: JSON.parse(a.links_json), createdAt: a.created_at, usernameChangedAt: a.username_changed_at,
      },
      privacy: db.one('SELECT * FROM privacy WHERE account_id = ?', id),
      interests: rows('SELECT interest FROM interests WHERE account_id = ?', id).map((r) => r.interest),
      passkeys: rows('SELECT id, name, created_at, last_used_at FROM credentials WHERE account_id = ?', id),
      devices: rows('SELECT id, name, platform, created_at, last_seen_at, revoked_at FROM devices WHERE account_id = ?', id),
      securityEvents: rows('SELECT kind, detail, created_at FROM security_events WHERE account_id = ? ORDER BY id', id),
      connections: rows('SELECT other_id, created_at FROM connections WHERE account_id = ?', id),
      follows: rows('SELECT followee_id, created_at FROM follows WHERE follower_id = ?', id),
      blocks: rows('SELECT blocked_id, created_at FROM blocks WHERE blocker_id = ?', id),
      audienceLists: rows('SELECT id, kind, name FROM audience_lists WHERE owner_id = ?', id).map((l) => ({
        ...l, members: rows('SELECT member_id FROM audience_list_members WHERE list_id = ?', l.id).map((r) => r.member_id),
      })),
      conversations: rows('SELECT conversation_id, role, state, joined_at FROM conversation_members WHERE account_id = ?', id),
      stories: rows('SELECT id, kind, media_id, text, caption, audience, created_at, expires_at, deleted_at FROM stories WHERE owner_id = ?', id),
      notes: rows('SELECT id, text, emoji, link, audience, created_at, expires_at, deleted_at FROM notes WHERE owner_id = ?', id),
      circles: rows('SELECT circle_id, role, state, joined_at FROM circle_members WHERE account_id = ?', id),
      circlePosts: rows('SELECT id, circle_id, channel_id, parent_id, body, created_at, deleted_at FROM circle_posts WHERE author_id = ?', id),
      media: rows('SELECT id, purpose, mime, size, created_at FROM media WHERE owner_id = ?', id),
      reportsFiled: rows('SELECT target_type, target_id, reason, created_at FROM reports WHERE reporter_id = ?', id),
    };
  }, { rate: { key: 'export', limit: 5, windowMs: 3_600_000, by: 'account' } });

  router.post('/v1/me/delete', (ctx) => {
    const id = ctx.auth.accountId;
    const a = db.one('SELECT * FROM accounts WHERE id = ?', id);
    if (String(ctx.body?.confirmUsername || '').toLowerCase().replace(/^@/, '') !== a.username) {
      throw badRequest('confirmation_required', 'Type your username to confirm');
    }
    const mediaIds = db.all('SELECT id FROM media WHERE owner_id = ?', id).map((r) => r.id);
    db.tx(() => {
      // Keep the username unavailable for a while so nobody can impersonate the deleted account.
      db.run('INSERT OR REPLACE INTO username_holds (skeleton, username, account_id, release_at) VALUES (?, ?, NULL, ?)', usernameSkeleton(a.username), a.username, ctx.now + DELETED_USERNAME_HOLD_MS);
      db.run('UPDATE messages SET ciphertext = NULL, deleted_at = ? WHERE sender_id = ? AND deleted_at IS NULL', ctx.now, id);
      db.run('UPDATE circle_posts SET body = \'\', deleted_at = ?, author_id = NULL WHERE author_id = ?', ctx.now, id);
      // Hand owned groups and Circles to the next admin/member, or remove empty ones.
      for (const { conversation_id: cid } of db.all("SELECT conversation_id FROM conversation_members WHERE account_id = ? AND role = 'owner'", id)) {
        const next = db.one(
          "SELECT account_id FROM conversation_members WHERE conversation_id = ? AND account_id != ? AND state = 'active' ORDER BY role = 'admin' DESC, joined_at LIMIT 1",
          cid, id,
        );
        if (next) db.run("UPDATE conversation_members SET role = 'owner' WHERE conversation_id = ? AND account_id = ?", cid, next.account_id);
      }
      for (const { circle_id: cid } of db.all("SELECT circle_id FROM circle_members WHERE account_id = ? AND role = 'owner'", id)) {
        const next = db.one(
          "SELECT account_id FROM circle_members WHERE circle_id = ? AND account_id != ? AND state = 'active' ORDER BY CASE role WHEN 'admin' THEN 0 WHEN 'moderator' THEN 1 ELSE 2 END, joined_at LIMIT 1",
          cid, id,
        );
        if (next) {
          db.run("UPDATE circle_members SET role = 'owner' WHERE circle_id = ? AND account_id = ?", cid, next.account_id);
          db.run('UPDATE circles SET owner_id = ? WHERE id = ?', next.account_id, cid);
        } else {
          db.run('DELETE FROM circles WHERE id = ?', cid);
        }
      }
      db.run('DELETE FROM accounts WHERE id = ?', id); // cascades to everything keyed by account
    });
    for (const m of mediaIds) deleteMediaFile(config, m);
    hub.disconnect({ accountId: id });
    return { deleted: true };
  }, { rate: { key: 'delete', limit: 3, windowMs: 3_600_000, by: 'account' } });
}
