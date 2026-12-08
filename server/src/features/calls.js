// EPISTO CONNECT call signalling. Media flows through LiveKit (WebRTC SFU);
// this server rings participants, tracks call state and mints short-lived
// LiveKit access tokens. Until LIVEKIT_* is configured, joining returns
// 503 calling_not_configured — the app must not pretend a call connected.
import { randomId } from '../lib/security.js';
import { signJwtHS256 } from '../lib/jwt.js';
import { badRequest, conflict, forbidden, notFound, unavailable } from '../lib/errors.js';
import { str, oneOf } from '../lib/validate.js';
import { requireMember, recipientIds } from './conversations.js';
import { isBlockedEither } from './graph.js';

export const RING_TIMEOUT_MS = 45_000;
const TOKEN_TTL_SEC = 2 * 3600;

export function livekitToken({ apiKey, apiSecret }, { identity, name, room, now, canPublish = true }) {
  const nowSec = Math.floor(now / 1000);
  return signJwtHS256({
    iss: apiKey,
    sub: identity,
    name,
    nbf: nowSec - 10,
    exp: nowSec + TOKEN_TTL_SEC,
    jti: randomId(9),
    video: { room, roomJoin: true, canPublish, canSubscribe: true, canPublishData: true },
  }, apiSecret);
}

function callDto(db, c) {
  const participants = db.all('SELECT account_id, state, joined_at, left_at FROM call_participants WHERE call_id = ?', c.id);
  return {
    id: c.id, conversationId: c.conversation_id, initiatorId: c.initiator_id, kind: c.kind, state: c.state,
    createdAt: c.created_at, startedAt: c.started_at, endedAt: c.ended_at,
    participants: participants.map((p) => ({ accountId: p.account_id, state: p.state, joinedAt: p.joined_at, leftAt: p.left_at })),
  };
}

export function endCall(db, hub, callId, now, reason = 'ended') {
  const c = db.one('SELECT * FROM calls WHERE id = ?', callId);
  if (!c || c.state === 'ended') return;
  db.tx(() => {
    db.run("UPDATE calls SET state = 'ended', ended_at = ? WHERE id = ?", now, callId);
    db.run("UPDATE call_participants SET state = 'missed' WHERE call_id = ? AND state = 'invited'", callId);
    db.run("UPDATE call_participants SET state = 'left', left_at = ? WHERE call_id = ? AND state = 'joined'", now, callId);
  });
  hub.emit(recipientIds(db, c.conversation_id), 'call.ended', { callId, conversationId: c.conversation_id, reason });
}

export function registerCallRoutes(router, { db, hub, config }) {
  const configured = () => !!(config.livekit.url && config.livekit.apiKey && config.livekit.apiSecret);

  router.get('/v1/calls/config', () => ({
    configured: configured(),
    provider: 'livekit',
    // Media is encrypted in transit (DTLS-SRTP) to the SFU. End-to-end media
    // encryption is designed (keys via MLS) but not implemented yet.
    endToEndEncrypted: false,
  }));

  router.post('/v1/calls', (ctx) => {
    const conversationId = str(ctx.body, 'conversationId', { max: 64 });
    const kind = oneOf(ctx.body, 'kind', ['voice', 'video']);
    const { conv } = requireMember(db, conversationId, ctx.auth.accountId);
    const members = recipientIds(db, conv.id);
    if (conv.type === 'direct') {
      const peer = members.find((id) => id !== ctx.auth.accountId);
      const peerState = peer && db.one('SELECT state FROM conversation_members WHERE conversation_id = ? AND account_id = ?', conv.id, peer)?.state;
      if (!peer || peerState !== 'active' || isBlockedEither(db, ctx.auth.accountId, peer)) throw forbidden('You can call once they accept your message request', 'call_not_allowed');
    }
    const existing = db.one("SELECT * FROM calls WHERE conversation_id = ? AND state IN ('ringing','active')", conv.id);
    if (existing) return { call: callDto(db, existing), existing: true, mediaConfigured: configured() };
    const id = randomId();
    db.tx(() => {
      db.run("INSERT INTO calls (id, conversation_id, initiator_id, kind, room, state, created_at) VALUES (?, ?, ?, ?, ?, 'ringing', ?)", id, conv.id, ctx.auth.accountId, kind, `episto-${randomId(12)}`, ctx.now);
      const active = db.all("SELECT account_id FROM conversation_members WHERE conversation_id = ? AND state = 'active'", conv.id);
      for (const m of active) {
        db.run('INSERT INTO call_participants (call_id, account_id, state) VALUES (?, ?, ?)', id, m.account_id, m.account_id === ctx.auth.accountId ? 'joined' : 'invited');
      }
    });
    const others = members.filter((m) => m !== ctx.auth.accountId);
    hub.emit(others, 'call.incoming', { callId: id, conversationId: conv.id, kind, from: ctx.auth.accountId });
    return { status: 201, body: { call: callDto(db, db.one('SELECT * FROM calls WHERE id = ?', id)), existing: false, mediaConfigured: configured() } };
  }, { rate: { key: 'call-create', limit: 30, windowMs: 600_000, by: 'account' } });

  const loadCall = (ctx) => {
    const c = db.one('SELECT * FROM calls WHERE id = ?', ctx.params.id);
    if (!c) throw notFound('Call not found');
    requireMember(db, c.conversation_id, ctx.auth.accountId);
    const p = db.one('SELECT * FROM call_participants WHERE call_id = ? AND account_id = ?', c.id, ctx.auth.accountId);
    if (!p) throw notFound('Call not found');
    return { c, p };
  };

  router.post('/v1/calls/:id/join', (ctx) => {
    const { c } = loadCall(ctx);
    if (c.state === 'ended') throw conflict('call_ended', 'This call has ended');
    if (!configured()) throw unavailable('calling_not_configured', 'Calling needs a LiveKit server. See docs/DEPLOYMENT.md.');
    const me = db.one('SELECT display_name FROM accounts WHERE id = ?', ctx.auth.accountId);
    const token = livekitToken(config.livekit, {
      identity: `${ctx.auth.accountId}:${ctx.auth.deviceId}`, name: me.display_name, room: c.room, now: ctx.now,
    });
    db.tx(() => {
      db.run("UPDATE call_participants SET state = 'joined', joined_at = COALESCE(joined_at, ?) WHERE call_id = ? AND account_id = ?", ctx.now, c.id, ctx.auth.accountId);
      const joined = db.one("SELECT COUNT(*) AS n FROM call_participants WHERE call_id = ? AND state = 'joined'", c.id).n;
      if (c.state === 'ringing' && joined >= 2) db.run("UPDATE calls SET state = 'active', started_at = ? WHERE id = ?", ctx.now, c.id);
    });
    hub.emit(recipientIds(db, c.conversation_id), 'call.participant_joined', { callId: c.id, accountId: ctx.auth.accountId });
    return { url: config.livekit.url, token, room: c.room, call: callDto(db, db.one('SELECT * FROM calls WHERE id = ?', c.id)) };
  });

  router.post('/v1/calls/:id/decline', (ctx) => {
    const { c, p } = loadCall(ctx);
    if (p.state !== 'invited') throw badRequest('not_ringing', 'Nothing to decline');
    db.run("UPDATE call_participants SET state = 'declined' WHERE call_id = ? AND account_id = ?", c.id, ctx.auth.accountId);
    hub.emit(recipientIds(db, c.conversation_id), 'call.declined', { callId: c.id, accountId: ctx.auth.accountId });
    const conv = db.one('SELECT type FROM conversations WHERE id = ?', c.conversation_id);
    const stillRinging = db.one("SELECT COUNT(*) AS n FROM call_participants WHERE call_id = ? AND state = 'invited'", c.id).n;
    if (conv.type === 'direct' || (stillRinging === 0 && c.state === 'ringing')) endCall(db, hub, c.id, ctx.now, 'declined');
    return { ok: true };
  });

  router.post('/v1/calls/:id/leave', (ctx) => {
    const { c } = loadCall(ctx);
    db.run("UPDATE call_participants SET state = 'left', left_at = ? WHERE call_id = ? AND account_id = ? AND state = 'joined'", ctx.now, c.id, ctx.auth.accountId);
    hub.emit(recipientIds(db, c.conversation_id), 'call.participant_left', { callId: c.id, accountId: ctx.auth.accountId });
    const conv = db.one('SELECT type FROM conversations WHERE id = ?', c.conversation_id);
    const joined = db.one("SELECT COUNT(*) AS n FROM call_participants WHERE call_id = ? AND state = 'joined'", c.id).n;
    if (conv.type === 'direct' || joined === 0) endCall(db, hub, c.id, ctx.now, 'ended');
    return { ok: true };
  });

  router.post('/v1/calls/:id/end', (ctx) => {
    const { c } = loadCall(ctx);
    const conv = db.one('SELECT type FROM conversations WHERE id = ?', c.conversation_id);
    if (conv.type === 'group' && c.initiator_id !== ctx.auth.accountId) throw forbidden('Only the person who started a group call can end it for everyone');
    endCall(db, hub, c.id, ctx.now, 'ended');
    return { ok: true };
  });

  router.get('/v1/calls/history', (ctx) => {
    const rows = db.all(
      `SELECT c.*, p.state AS my_state FROM calls c JOIN call_participants p ON p.call_id = c.id
        WHERE p.account_id = ? ORDER BY c.created_at DESC LIMIT 100`,
      ctx.auth.accountId,
    );
    return { calls: rows.map((c) => ({ ...callDto(db, c), myState: c.my_state, missed: c.my_state === 'missed' })) };
  });
}
