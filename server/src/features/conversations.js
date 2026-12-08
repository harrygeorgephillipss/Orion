// Conversations, message delivery and group administration.
//
// The server is an MLS Delivery Service: it orders opaque ciphertext per
// conversation (seq), accepts at most one Commit per epoch, routes Welcome
// messages to specific devices, and enforces membership and permissions.
// It never decrypts or inspects message contents.
import { randomId, sha256b64url } from '../lib/security.js';
import { isBase64 } from '../lib/encoding.js';
import { badRequest, conflict, forbidden, notFound } from '../lib/errors.js';
import { str, oneOf, idList, int, bool } from '../lib/validate.js';
import { isBlockedEither, areConnected, privacyOf, accountsById } from './graph.js';

export const MAX_GROUP_MEMBERS = 256;
const MAX_CIPHERTEXT_B64 = 90_000; // ~64 KB of binary
const DELETE_WINDOW_MS = 48 * 3_600_000;
const REQUEST_MESSAGE_LIMIT = 3;
const DISAPPEAR_OPTIONS = [300, 3600, 86_400, 604_800, 7_776_000];
const VISIBLE_STATES = ['active', 'request'];

export function memberOf(db, conversationId, accountId) {
  return db.one('SELECT * FROM conversation_members WHERE conversation_id = ? AND account_id = ?', conversationId, accountId);
}

export function recipientIds(db, conversationId) {
  return db
    .all("SELECT account_id FROM conversation_members WHERE conversation_id = ? AND state IN ('active','request')", conversationId)
    .map((r) => r.account_id);
}

/** Returns { conv, member } or throws 404 (never reveals that a conversation exists). */
export function requireMember(db, conversationId, accountId, states = ['active']) {
  const conv = db.one('SELECT * FROM conversations WHERE id = ?', conversationId);
  const member = conv && memberOf(db, conversationId, accountId);
  if (!conv || !member || !states.includes(member.state)) throw notFound('Conversation not found');
  return { conv, member };
}

const isAdmin = (m) => m.role === 'owner' || m.role === 'admin';

function initialState(db, inviterId, targetId) {
  if (areConnected(db, inviterId, targetId)) return 'active';
  return privacyOf(db, targetId)?.dm_policy === 'everyone' ? 'active' : 'request';
}

/** `now` hides disappearing messages the moment they expire, before the retention job erases them. */
export function messageDto(m, now = null) {
  const gone = !!m.deleted_at || (now !== null && m.expires_at !== null && m.expires_at <= now);
  return {
    id: m.id,
    conversationId: m.conversation_id,
    seq: m.seq,
    senderId: m.sender_id,
    senderDeviceId: m.sender_device_id,
    clientMsgId: m.client_msg_id,
    kind: m.kind,
    scheme: m.scheme,
    epoch: m.epoch,
    ciphertext: gone ? null : m.ciphertext,
    deleted: gone,
    createdAt: m.created_at,
    expiresAt: m.expires_at,
  };
}

export function conversationDto(db, conv, viewerId) {
  const me = memberOf(db, conv.id, viewerId);
  const members = db.all(
    "SELECT account_id, role, state, delivered_seq, read_seq, joined_at FROM conversation_members WHERE conversation_id = ? AND state IN ('active','request')",
    conv.id,
  );
  const people = accountsById(db, members.map((m) => m.account_id));
  const unread = me
    ? db.one(
        'SELECT COUNT(*) AS n FROM messages WHERE conversation_id = ? AND seq > ? AND seq > ? AND sender_id != ? AND kind = \'application\' AND deleted_at IS NULL',
        conv.id, me.read_seq, me.joined_seq, viewerId,
      ).n
    : 0;
  const last = db.one('SELECT sender_id, created_at, kind FROM messages WHERE conversation_id = ? AND kind = \'application\' ORDER BY seq DESC LIMIT 1', conv.id);
  return {
    id: conv.id,
    type: conv.type,
    title: conv.title,
    description: conv.description,
    avatarMediaId: conv.avatar_media_id,
    createdAt: conv.created_at,
    lastSeq: conv.last_seq,
    lastMessageAt: conv.last_message_at,
    lastSenderId: last?.sender_id ?? null,
    mlsEpoch: conv.mls_epoch,
    disappearSeconds: conv.disappear_seconds,
    settings: { whoCanSend: conv.who_can_send, whoCanEdit: conv.who_can_edit, whoCanAdd: conv.who_can_add },
    me: me && {
      role: me.role, state: me.state, deliveredSeq: me.delivered_seq, readSeq: me.read_seq, joinedSeq: me.joined_seq,
      mutedUntil: me.muted_until, archived: !!me.archived,
    },
    unread,
    members: members.map((m) => {
      const showRead = privacyOf(db, m.account_id)?.read_receipts;
      return {
        account: people.get(m.account_id),
        role: m.role,
        state: m.state,
        deliveredSeq: m.delivered_seq,
        readSeq: showRead ? m.read_seq : null,
      };
    }),
  };
}

/** Adds members to a group. Returns the ids actually added. Caller holds a transaction. */
export function addMembersInternal(db, conv, inviterId, accountIds, now, { viaInvite = false } = {}) {
  const added = [];
  const count = db.one("SELECT COUNT(*) AS n FROM conversation_members WHERE conversation_id = ? AND state IN ('active','request')", conv.id).n;
  let room = MAX_GROUP_MEMBERS - count;
  for (const id of accountIds) {
    if (room <= 0) throw conflict('group_full', `Groups are limited to ${MAX_GROUP_MEMBERS} members`);
    if (!db.one('SELECT 1 FROM accounts WHERE id = ?', id)) continue;
    if (!viaInvite && isBlockedEither(db, inviterId, id)) continue;
    const existing = memberOf(db, conv.id, id);
    if (existing && VISIBLE_STATES.includes(existing.state)) continue;
    const state = viaInvite ? 'active' : initialState(db, inviterId, id);
    db.run(
      `INSERT INTO conversation_members (conversation_id, account_id, role, state, joined_at, joined_seq, delivered_seq, read_seq)
       VALUES (?, ?, 'member', ?, ?, ?, ?, ?)
       ON CONFLICT (conversation_id, account_id) DO UPDATE SET role = 'member', state = excluded.state, joined_at = excluded.joined_at,
         joined_seq = excluded.joined_seq, delivered_seq = excluded.delivered_seq, read_seq = excluded.read_seq, archived = 0, requests_sent = 0`,
      conv.id, id, state, now, conv.last_seq, conv.last_seq, conv.last_seq,
    );
    added.push(id);
    room--;
  }
  return added;
}

function transferOwnershipIfNeeded(db, convId) {
  const owner = db.one("SELECT 1 FROM conversation_members WHERE conversation_id = ? AND role = 'owner' AND state = 'active'", convId);
  if (owner) return;
  const next =
    db.one("SELECT account_id FROM conversation_members WHERE conversation_id = ? AND state = 'active' AND role = 'admin' ORDER BY joined_at LIMIT 1", convId) ||
    db.one("SELECT account_id FROM conversation_members WHERE conversation_id = ? AND state = 'active' ORDER BY joined_at LIMIT 1", convId);
  if (next) db.run("UPDATE conversation_members SET role = 'owner' WHERE conversation_id = ? AND account_id = ?", convId, next.account_id);
}

export function registerConversationRoutes(router, { db, config, hub }) {
  const emitConv = (convId, event, data, opts) => hub.emit(recipientIds(db, convId), event, data, opts);

  router.post('/v1/conversations/direct', (ctx) => {
    const me = ctx.auth.accountId;
    const otherId = str(ctx.body, 'accountId', { max: 64 });
    if (otherId === me) throw badRequest('invalid_target', 'You cannot message yourself');
    if (!db.one('SELECT 1 FROM accounts WHERE id = ?', otherId) || isBlockedEither(db, me, otherId)) throw notFound('Account not found');
    const directKey = [me, otherId].sort().join(':');

    const result = db.tx(() => {
      const existing = db.one('SELECT * FROM conversations WHERE direct_key = ?', directKey);
      if (existing) {
        const mine = memberOf(db, existing.id, me);
        if (mine.state !== 'active') db.run("UPDATE conversation_members SET state = 'active', archived = 0 WHERE conversation_id = ? AND account_id = ?", existing.id, me);
        return { conv: existing, created: false, peerState: memberOf(db, existing.id, otherId).state };
      }
      const policy = privacyOf(db, otherId).dm_policy;
      const connected = areConnected(db, me, otherId);
      if (policy === 'connections' && !connected) throw forbidden('This person only accepts messages from connections', 'dm_not_allowed');
      const peerState = connected || policy === 'everyone' ? 'active' : 'request';
      const id = randomId();
      db.run('INSERT INTO conversations (id, type, direct_key, created_by, created_at) VALUES (?, \'direct\', ?, ?, ?)', id, directKey, me, ctx.now);
      db.run("INSERT INTO conversation_members (conversation_id, account_id, role, state, joined_at) VALUES (?, ?, 'member', 'active', ?)", id, me, ctx.now);
      db.run("INSERT INTO conversation_members (conversation_id, account_id, role, state, joined_at) VALUES (?, ?, 'member', ?, ?)", id, otherId, peerState, ctx.now);
      return { conv: db.one('SELECT * FROM conversations WHERE id = ?', id), created: true, peerState };
    });
    if (result.created) hub.emit([otherId], 'conversation.new', { conversationId: result.conv.id, request: result.peerState === 'request' });
    return { status: result.created ? 201 : 200, body: { conversation: conversationDto(db, result.conv, me) } };
  }, { rate: { key: 'conv-create', limit: 60, windowMs: 3_600_000, by: 'account' } });

  router.post('/v1/conversations/group', (ctx) => {
    const me = ctx.auth.accountId;
    const title = str(ctx.body, 'title', { min: 1, max: 80 });
    const description = str(ctx.body, 'description', { optional: true, max: 500 }) ?? '';
    const memberIds = idList(ctx.body, 'memberIds', { max: MAX_GROUP_MEMBERS - 1 }).filter((id) => id !== me);
    const conv = db.tx(() => {
      const id = randomId();
      db.run('INSERT INTO conversations (id, type, title, description, created_by, created_at) VALUES (?, \'group\', ?, ?, ?, ?)', id, title, description, me, ctx.now);
      db.run("INSERT INTO conversation_members (conversation_id, account_id, role, state, joined_at) VALUES (?, ?, 'owner', 'active', ?)", id, me, ctx.now);
      const c = db.one('SELECT * FROM conversations WHERE id = ?', id);
      c.added = addMembersInternal(db, c, me, memberIds, ctx.now);
      return c;
    });
    for (const id of conv.added) hub.emit([id], 'conversation.new', { conversationId: conv.id, request: memberOf(db, conv.id, id).state === 'request' });
    return { status: 201, body: { conversation: conversationDto(db, conv, me) } };
  }, { rate: { key: 'conv-create', limit: 60, windowMs: 3_600_000, by: 'account' } });

  router.get('/v1/conversations', (ctx) => {
    const filter = ctx.query.get('filter') || 'inbox';
    let where = "m.state = 'active' AND m.archived = 0";
    if (filter === 'requests') where = "m.state = 'request'";
    else if (filter === 'archived') where = "m.state = 'active' AND m.archived = 1";
    else if (filter === 'all') where = "m.state IN ('active','request')";
    const rows = db.all(
      `SELECT c.* FROM conversations c JOIN conversation_members m ON m.conversation_id = c.id
        WHERE m.account_id = ? AND ${where}
        ORDER BY COALESCE(c.last_message_at, c.created_at) DESC LIMIT 500`,
      ctx.auth.accountId,
    );
    return { conversations: rows.map((c) => conversationDto(db, c, ctx.auth.accountId)) };
  });

  router.get('/v1/conversations/:id', (ctx) => {
    const { conv } = requireMember(db, ctx.params.id, ctx.auth.accountId, VISIBLE_STATES);
    return { conversation: conversationDto(db, conv, ctx.auth.accountId) };
  });

  router.patch('/v1/conversations/:id', (ctx) => {
    const b = ctx.body;
    const { conv, member } = requireMember(db, ctx.params.id, ctx.auth.accountId);
    const sets = [];
    const vals = [];
    const canEdit = conv.type === 'direct' || conv.who_can_edit === 'all' || isAdmin(member);
    const info = ['title', 'description', 'avatarMediaId'].some((f) => b[f] !== undefined);
    if (info) {
      if (conv.type !== 'group') throw badRequest('not_group', 'Only groups have a title, description and photo');
      if (!canEdit) throw forbidden('Only admins can edit group info');
      if (b.title !== undefined) { sets.push('title = ?'); vals.push(str(b, 'title', { min: 1, max: 80 })); }
      if (b.description !== undefined) { sets.push('description = ?'); vals.push(str(b, 'description', { optional: true, max: 500 }) ?? ''); }
      if (b.avatarMediaId !== undefined) {
        if (b.avatarMediaId !== null && !db.one("SELECT 1 FROM media WHERE id = ? AND owner_id = ? AND purpose = 'avatar'", b.avatarMediaId, ctx.auth.accountId)) {
          throw badRequest('invalid_field', 'avatarMediaId must be an avatar image you uploaded', { field: 'avatarMediaId' });
        }
        sets.push('avatar_media_id = ?'); vals.push(b.avatarMediaId);
      }
    }
    const settings = [['whoCanSend', 'who_can_send'], ['whoCanEdit', 'who_can_edit'], ['whoCanAdd', 'who_can_add']].filter(([f]) => b[f] !== undefined);
    if (settings.length) {
      if (conv.type !== 'group' || !isAdmin(member)) throw forbidden('Only group admins can change permissions');
      for (const [f, col] of settings) { sets.push(`${col} = ?`); vals.push(oneOf(b, f, ['all', 'admins'])); }
    }
    if (b.disappearSeconds !== undefined) {
      if (!canEdit) throw forbidden('Only admins can change disappearing messages');
      if (b.disappearSeconds !== null && !DISAPPEAR_OPTIONS.includes(b.disappearSeconds)) {
        throw badRequest('invalid_field', `disappearSeconds must be null or one of ${DISAPPEAR_OPTIONS.join(', ')}`, { field: 'disappearSeconds' });
      }
      sets.push('disappear_seconds = ?'); vals.push(b.disappearSeconds);
    }
    if (!sets.length) return { conversation: conversationDto(db, conv, ctx.auth.accountId) };
    db.run(`UPDATE conversations SET ${sets.join(', ')} WHERE id = ?`, ...vals, conv.id);
    const updated = db.one('SELECT * FROM conversations WHERE id = ?', conv.id);
    emitConv(conv.id, 'conversation.updated', { conversationId: conv.id, by: ctx.auth.accountId });
    return { conversation: conversationDto(db, updated, ctx.auth.accountId) };
  });

  router.patch('/v1/conversations/:id/me', (ctx) => {
    const { conv } = requireMember(db, ctx.params.id, ctx.auth.accountId, VISIBLE_STATES);
    if (ctx.body.mutedUntil !== undefined) {
      const v = ctx.body.mutedUntil === null ? null : int(ctx.body, 'mutedUntil', { min: 0 });
      db.run('UPDATE conversation_members SET muted_until = ? WHERE conversation_id = ? AND account_id = ?', v, conv.id, ctx.auth.accountId);
    }
    if (ctx.body.archived !== undefined) {
      db.run('UPDATE conversation_members SET archived = ? WHERE conversation_id = ? AND account_id = ?', bool(ctx.body, 'archived', { optional: false }), conv.id, ctx.auth.accountId);
    }
    return { conversation: conversationDto(db, conv, ctx.auth.accountId) };
  });

  router.post('/v1/conversations/:id/accept', (ctx) => {
    const { conv } = requireMember(db, ctx.params.id, ctx.auth.accountId, ['request']);
    db.run("UPDATE conversation_members SET state = 'active' WHERE conversation_id = ? AND account_id = ?", conv.id, ctx.auth.accountId);
    emitConv(conv.id, 'conversation.request_accepted', { conversationId: conv.id, accountId: ctx.auth.accountId });
    return { conversation: conversationDto(db, conv, ctx.auth.accountId) };
  });

  router.post('/v1/conversations/:id/decline', (ctx) => {
    const { conv } = requireMember(db, ctx.params.id, ctx.auth.accountId, ['request']);
    db.run("UPDATE conversation_members SET state = 'declined' WHERE conversation_id = ? AND account_id = ?", conv.id, ctx.auth.accountId);
    return { ok: true }; // The sender is not told.
  });

  // ── Members ───────────────────────────────────────────────────────────
  router.post('/v1/conversations/:id/members', (ctx) => {
    const { conv, member } = requireMember(db, ctx.params.id, ctx.auth.accountId);
    if (conv.type !== 'group') throw badRequest('not_group', 'You can only add people to groups');
    if (conv.who_can_add === 'admins' && !isAdmin(member)) throw forbidden('Only admins can add members');
    const ids = idList(ctx.body, 'accountIds', { max: 100 }).filter((id) => id !== ctx.auth.accountId);
    const added = db.tx(() => addMembersInternal(db, conv, ctx.auth.accountId, ids, ctx.now));
    for (const id of added) hub.emit([id], 'conversation.new', { conversationId: conv.id, request: memberOf(db, conv.id, id).state === 'request' });
    emitConv(conv.id, 'conversation.members_added', { conversationId: conv.id, accountIds: added, by: ctx.auth.accountId });
    return { added, conversation: conversationDto(db, db.one('SELECT * FROM conversations WHERE id = ?', conv.id), ctx.auth.accountId) };
  });

  router.delete('/v1/conversations/:id/members/:accountId', (ctx) => {
    const me = ctx.auth.accountId;
    const targetId = ctx.params.accountId;
    const { conv, member } = requireMember(db, ctx.params.id, me, targetId === me ? VISIBLE_STATES : ['active']);
    if (conv.type !== 'group') throw badRequest('not_group', 'Direct conversations have no members to remove');
    const target = memberOf(db, conv.id, targetId);
    if (!target || !VISIBLE_STATES.includes(target.state)) throw notFound('Member not found');
    const recipientsBefore = recipientIds(db, conv.id);
    db.tx(() => {
      if (targetId === me) {
        db.run("UPDATE conversation_members SET state = 'left', role = 'member' WHERE conversation_id = ? AND account_id = ?", conv.id, me);
      } else {
        const allowed = member.role === 'owner' || (member.role === 'admin' && target.role === 'member');
        if (!allowed) throw forbidden('You cannot remove this member');
        db.run("UPDATE conversation_members SET state = 'removed', role = 'member' WHERE conversation_id = ? AND account_id = ?", conv.id, targetId);
      }
      transferOwnershipIfNeeded(db, conv.id);
    });
    // Remaining members must commit an MLS Remove for the departed member's devices.
    hub.emit(recipientsBefore, 'conversation.member_removed', { conversationId: conv.id, accountId: targetId, by: me, left: targetId === me });
    return { ok: true };
  });

  router.patch('/v1/conversations/:id/members/:accountId', (ctx) => {
    const { conv, member } = requireMember(db, ctx.params.id, ctx.auth.accountId);
    const role = oneOf(ctx.body, 'role', ['owner', 'admin', 'member']);
    if (conv.type !== 'group' || member.role !== 'owner') throw forbidden('Only the group owner can change roles');
    const target = memberOf(db, conv.id, ctx.params.accountId);
    if (!target || target.state !== 'active' || target.account_id === ctx.auth.accountId) throw notFound('Member not found');
    db.tx(() => {
      db.run('UPDATE conversation_members SET role = ? WHERE conversation_id = ? AND account_id = ?', role, conv.id, target.account_id);
      if (role === 'owner') db.run("UPDATE conversation_members SET role = 'admin' WHERE conversation_id = ? AND account_id = ?", conv.id, ctx.auth.accountId);
    });
    emitConv(conv.id, 'conversation.updated', { conversationId: conv.id, by: ctx.auth.accountId });
    return { conversation: conversationDto(db, conv, ctx.auth.accountId) };
  });

  // ── Messages ──────────────────────────────────────────────────────────
  router.post('/v1/conversations/:id/messages', (ctx) => {
    const me = ctx.auth.accountId;
    const b = ctx.body;
    const clientMsgId = str(b, 'clientMsgId', { min: 8, max: 64 });
    if (!/^[A-Za-z0-9_-]+$/.test(clientMsgId)) throw badRequest('invalid_field', 'clientMsgId must be URL-safe', { field: 'clientMsgId' });
    const kind = oneOf(b, 'kind', ['application', 'commit', 'proposal'], { optional: true, fallback: 'application' });
    const scheme = oneOf(b, 'scheme', ['mls', 'dev-plain-v0']);
    if (scheme === 'dev-plain-v0' && !config.allowDevPlaintext) {
      throw forbidden('This server only accepts end-to-end encrypted (MLS) messages', 'encryption_required');
    }
    if (scheme === 'dev-plain-v0' && kind !== 'application') throw badRequest('invalid_field', 'dev-plain-v0 supports application messages only');
    if (!isBase64(b.ciphertext) || b.ciphertext.length === 0 || b.ciphertext.length > MAX_CIPHERTEXT_B64) {
      throw badRequest('invalid_field', 'ciphertext must be base64 and at most 64 KB', { field: 'ciphertext' });
    }

    const result = db.tx(() => {
      const dup = db.one('SELECT * FROM messages WHERE sender_id = ? AND client_msg_id = ?', me, clientMsgId);
      if (dup) {
        if (dup.conversation_id !== ctx.params.id) throw conflict('client_msg_id_reused', 'clientMsgId already used in another conversation');
        return { message: dup, duplicate: true };
      }
      const conv = db.one('SELECT * FROM conversations WHERE id = ?', ctx.params.id);
      const member = conv && memberOf(db, conv.id, me);
      if (!conv || !member) throw notFound('Conversation not found');
      if (member.state === 'request') throw forbidden('Accept this request before replying', 'accept_request_first');
      if (member.state !== 'active') throw notFound('Conversation not found');

      if (conv.type === 'direct') {
        const peer = db.one('SELECT * FROM conversation_members WHERE conversation_id = ? AND account_id != ?', conv.id, me);
        if (isBlockedEither(db, me, peer.account_id)) throw forbidden('You cannot message this person', 'blocked');
        if (peer.state === 'declined') throw forbidden('You cannot message this person', 'blocked');
        if (peer.state === 'request' && kind === 'application') {
          if (member.requests_sent >= REQUEST_MESSAGE_LIMIT) throw forbidden('Wait for them to accept your message request', 'request_limit');
          db.run('UPDATE conversation_members SET requests_sent = requests_sent + 1 WHERE conversation_id = ? AND account_id = ?', conv.id, me);
        }
      } else if (kind === 'application' && conv.who_can_send === 'admins' && !isAdmin(member)) {
        throw forbidden('Only admins can send messages in this group', 'announcement_only');
      }

      let epoch = null;
      if (kind !== 'application' || scheme === 'mls') epoch = int(b, 'epoch', { min: 0 });
      if (kind === 'commit') {
        if (epoch !== conv.mls_epoch) throw conflict('stale_epoch', 'Another commit was accepted first; process it and retry', { currentEpoch: conv.mls_epoch });
        db.run('UPDATE conversations SET mls_epoch = mls_epoch + 1 WHERE id = ?', conv.id);
      }

      const seq = conv.last_seq + 1;
      const id = randomId();
      const expiresAt = conv.disappear_seconds && kind === 'application' ? ctx.now + conv.disappear_seconds * 1000 : null;
      db.run(
        `INSERT INTO messages (id, conversation_id, seq, sender_id, sender_device_id, client_msg_id, kind, scheme, epoch, ciphertext, created_at, expires_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        id, conv.id, seq, me, ctx.auth.deviceId, clientMsgId, kind, scheme, epoch, b.ciphertext, ctx.now, expiresAt,
      );
      db.run(
        'UPDATE conversations SET last_seq = ?, last_message_at = CASE WHEN ? = \'application\' THEN ? ELSE last_message_at END WHERE id = ?',
        seq, kind, ctx.now, conv.id,
      );
      db.run('UPDATE conversation_members SET delivered_seq = ?, read_seq = ? WHERE conversation_id = ? AND account_id = ?', seq, seq, conv.id, me);
      return { message: db.one('SELECT * FROM messages WHERE id = ?', id), duplicate: false };
    });

    const dto = messageDto(result.message);
    if (!result.duplicate) emitConv(dto.conversationId, 'message.new', dto, { exceptDeviceId: ctx.auth.deviceId });
    return { status: result.duplicate ? 200 : 201, body: { message: dto, duplicate: result.duplicate } };
  }, { rate: { key: 'send', limit: 120, windowMs: 60_000, by: 'account' } });

  router.get('/v1/conversations/:id/messages', (ctx) => {
    const { conv, member } = requireMember(db, ctx.params.id, ctx.auth.accountId, VISIBLE_STATES);
    const limit = Math.min(Math.max(Number(ctx.query.get('limit')) || 50, 1), 200);
    const after = ctx.query.get('after');
    const before = ctx.query.get('before');
    let rows;
    if (before !== null) {
      rows = db.all(
        'SELECT * FROM messages WHERE conversation_id = ? AND seq > ? AND seq < ? ORDER BY seq DESC LIMIT ?',
        conv.id, member.joined_seq, Number(before) || 0, limit,
      ).reverse();
    } else {
      rows = db.all(
        'SELECT * FROM messages WHERE conversation_id = ? AND seq > ? AND seq > ? ORDER BY seq ASC LIMIT ?',
        conv.id, member.joined_seq, Number(after) || 0, limit,
      );
    }
    return { messages: rows.map((m) => messageDto(m, ctx.now)), lastSeq: conv.last_seq, hasMore: rows.length === limit };
  });

  router.delete('/v1/conversations/:id/messages/:messageId', (ctx) => {
    const { conv, member } = requireMember(db, ctx.params.id, ctx.auth.accountId);
    const msg = db.one('SELECT * FROM messages WHERE id = ? AND conversation_id = ?', ctx.params.messageId, conv.id);
    if (!msg || msg.deleted_at) throw notFound('Message not found');
    const own = msg.sender_id === ctx.auth.accountId;
    const moderator = conv.type === 'group' && isAdmin(member);
    if (!own && !moderator) throw forbidden('You can only delete your own messages');
    if (own && !moderator && ctx.now - msg.created_at > DELETE_WINDOW_MS) throw forbidden('Messages can be deleted for everyone within 48 hours', 'delete_window_passed');
    db.run('UPDATE messages SET ciphertext = NULL, deleted_at = ? WHERE id = ?', ctx.now, msg.id);
    db.run('DELETE FROM pins WHERE message_id = ?', msg.id);
    emitConv(conv.id, 'message.deleted', { conversationId: conv.id, messageId: msg.id, seq: msg.seq, by: ctx.auth.accountId });
    return { ok: true };
  });

  router.post('/v1/conversations/:id/receipts', (ctx) => {
    const { conv, member } = requireMember(db, ctx.params.id, ctx.auth.accountId, VISIBLE_STATES);
    const delivered = ctx.body.deliveredSeq === undefined ? null : int(ctx.body, 'deliveredSeq', { min: 0 });
    const read = ctx.body.readSeq === undefined ? null : int(ctx.body, 'readSeq', { min: 0 });
    const newDelivered = Math.min(conv.last_seq, Math.max(member.delivered_seq, delivered ?? 0, read ?? 0));
    const newRead = Math.min(conv.last_seq, Math.max(member.read_seq, read ?? 0));
    if (newDelivered === member.delivered_seq && newRead === member.read_seq) return { deliveredSeq: newDelivered, readSeq: newRead };
    db.run('UPDATE conversation_members SET delivered_seq = ?, read_seq = ? WHERE conversation_id = ? AND account_id = ?', newDelivered, newRead, conv.id, ctx.auth.accountId);
    const shareRead = !!privacyOf(db, ctx.auth.accountId)?.read_receipts;
    emitConv(conv.id, 'receipt', {
      conversationId: conv.id, accountId: ctx.auth.accountId, deliveredSeq: newDelivered, readSeq: shareRead ? newRead : null,
    });
    return { deliveredSeq: newDelivered, readSeq: newRead };
  }, { rate: { key: 'receipts', limit: 600, windowMs: 60_000, by: 'account' } });

  // MLS Welcome messages for newly added devices.
  router.post('/v1/conversations/:id/welcome', (ctx) => {
    const { conv } = requireMember(db, ctx.params.id, ctx.auth.accountId);
    const recipients = ctx.body?.recipients;
    if (!Array.isArray(recipients) || recipients.length === 0 || recipients.length > 500) throw badRequest('invalid_field', 'recipients must be a non-empty list');
    const delivered = db.tx(() => recipients.map((r, i) => {
      if (typeof r?.deviceId !== 'string' || !isBase64(r.payload) || r.payload.length > MAX_CIPHERTEXT_B64) {
        throw badRequest('invalid_field', `recipients[${i}] is invalid`);
      }
      const dev = db.one('SELECT account_id FROM devices WHERE id = ? AND revoked_at IS NULL', r.deviceId);
      const m = dev && memberOf(db, conv.id, dev.account_id);
      if (!m || !VISIBLE_STATES.includes(m.state)) throw forbidden(`recipients[${i}] is not a member device`);
      db.run(
        "INSERT INTO device_inbox (device_id, kind, conversation_id, sender_id, payload, created_at) VALUES (?, 'welcome', ?, ?, ?, ?)",
        r.deviceId, conv.id, ctx.auth.accountId, r.payload, ctx.now,
      );
      return { accountId: dev.account_id, deviceId: r.deviceId };
    }));
    for (const d of delivered) hub.emitToDevice(d.accountId, d.deviceId, 'device.inbox', { kind: 'welcome', conversationId: conv.id });
    return { delivered: delivered.length };
  });

  // ── Pins ──────────────────────────────────────────────────────────────
  router.get('/v1/conversations/:id/pins', (ctx) => {
    const { conv } = requireMember(db, ctx.params.id, ctx.auth.accountId, VISIBLE_STATES);
    return { pins: db.all('SELECT message_id AS messageId, pinned_by AS pinnedBy, created_at AS createdAt FROM pins WHERE conversation_id = ? ORDER BY created_at DESC', conv.id) };
  });

  router.post('/v1/conversations/:id/pins', (ctx) => {
    const { conv, member } = requireMember(db, ctx.params.id, ctx.auth.accountId);
    if (conv.type === 'group' && conv.who_can_edit === 'admins' && !isAdmin(member)) throw forbidden('Only admins can pin messages');
    const messageId = str(ctx.body, 'messageId', { max: 64 });
    const msg = db.one('SELECT id FROM messages WHERE id = ? AND conversation_id = ? AND deleted_at IS NULL', messageId, conv.id);
    if (!msg) throw notFound('Message not found');
    if (db.one('SELECT COUNT(*) AS n FROM pins WHERE conversation_id = ?', conv.id).n >= 10) throw conflict('limit_reached', 'Up to 10 pinned messages');
    db.run('INSERT OR IGNORE INTO pins (conversation_id, message_id, pinned_by, created_at) VALUES (?, ?, ?, ?)', conv.id, msg.id, ctx.auth.accountId, ctx.now);
    emitConv(conv.id, 'conversation.pins_changed', { conversationId: conv.id });
    return { ok: true };
  });

  router.delete('/v1/conversations/:id/pins/:messageId', (ctx) => {
    const { conv, member } = requireMember(db, ctx.params.id, ctx.auth.accountId);
    if (conv.type === 'group' && conv.who_can_edit === 'admins' && !isAdmin(member)) throw forbidden('Only admins can unpin messages');
    db.run('DELETE FROM pins WHERE conversation_id = ? AND message_id = ?', conv.id, ctx.params.messageId);
    emitConv(conv.id, 'conversation.pins_changed', { conversationId: conv.id });
    return { ok: true };
  });

  // ── Invite links ──────────────────────────────────────────────────────
  router.post('/v1/conversations/:id/invites', (ctx) => {
    const { conv, member } = requireMember(db, ctx.params.id, ctx.auth.accountId);
    if (conv.type !== 'group') throw badRequest('not_group', 'Invite links are for groups');
    if (conv.who_can_add === 'admins' && !isAdmin(member)) throw forbidden('Only admins can create invite links');
    const hours = int(ctx.body, 'expiresInHours', { min: 1, max: 720, optional: true }) ?? 168;
    const maxUses = int(ctx.body, 'maxUses', { min: 1, max: 1000, optional: true });
    const token = randomId(18);
    const hash = sha256b64url(token);
    db.run(
      "INSERT INTO invites (token_hash, target_type, target_id, created_by, created_at, expires_at, max_uses) VALUES (?, 'conversation', ?, ?, ?, ?, ?)",
      hash, conv.id, ctx.auth.accountId, ctx.now, ctx.now + hours * 3_600_000, maxUses,
    );
    return { status: 201, body: { inviteId: hash, token, url: `${config.publicUrl.replace(/\/$/, '')}/join/${token}`, expiresAt: ctx.now + hours * 3_600_000 } };
  });
}

/** Handles client → server WebSocket messages (typing indicators). */
export function handleRealtimeMessage({ db, hub }, identity, msg) {
  if (msg?.type === 'typing') {
    if (typeof msg.conversationId !== 'string') return;
    const m = memberOf(db, msg.conversationId, identity.accountId);
    if (!m || m.state !== 'active') return;
    const others = recipientIds(db, msg.conversationId).filter((id) => id !== identity.accountId);
    hub.emit(others, 'typing', { conversationId: msg.conversationId, accountId: identity.accountId, typing: !!msg.typing });
    return;
  }
  const e = new Error('unknown message type');
  e.code = 'unknown_type';
  throw e;
}
