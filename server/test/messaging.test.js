import { test, describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { startServer, register, connectPair, openSocket, b64, cmid, sleep, call } from './helpers/harness.js';

const send = (u, convId, text, extra = {}) =>
  u.post(`/v1/conversations/${convId}/messages`, { clientMsgId: extra.clientMsgId ?? cmid(), scheme: 'dev-plain-v0', ciphertext: b64(JSON.stringify({ text })), ...extra });

describe('one-to-one messaging', () => {
  let srv, a, b, conv, sa, sb;
  before(async () => {
    srv = await startServer();
    a = await register(srv, 'alice');
    b = await register(srv, 'bob');
    await connectPair(a, b);
    conv = (await a.post('/v1/conversations/direct', { accountId: b.id })).body.conversation;
    sa = await openSocket(srv, a.token);
    sb = await openSocket(srv, b.token);
  });
  after(async () => { sa.close(); sb.close(); await srv.close(); });

  test('two separately registered accounts exchange messages in real time', async () => {
    assert.equal(conv.type, 'direct');
    assert.equal(conv.members.find((m) => m.account.id === b.id).state, 'active', 'connections skip the request inbox');
    const res = await send(a, conv.id, 'hello bob');
    assert.equal(res.status, 201);
    assert.equal(res.body.message.seq, 1);
    const got = await sb.waitFor('message.new', (m) => m.id === res.body.message.id);
    assert.equal(JSON.parse(Buffer.from(got.ciphertext, 'base64')).text, 'hello bob');
    assert.equal(got.senderId, a.id);

    const reply = await send(b, conv.id, 'hi alice');
    const got2 = await sa.waitFor('message.new', (m) => m.id === reply.body.message.id);
    assert.equal(got2.seq, 2);
  });

  test('retries with the same clientMsgId never create duplicates', async () => {
    const id = cmid();
    const first = await send(a, conv.id, 'once', { clientMsgId: id });
    const again = await send(a, conv.id, 'once', { clientMsgId: id });
    assert.equal(first.status, 201);
    assert.equal(again.status, 200);
    assert.equal(again.body.duplicate, true);
    assert.equal(again.body.message.id, first.body.message.id);
    await sleep(50);
    assert.equal(sb.events.filter((e) => e.event === 'message.new' && e.data.id === first.body.message.id).length, 1);
  });

  test('offline messages are delivered in order after reconnecting', async () => {
    sb.close();
    await sleep(30);
    const sent = [];
    for (const t of ['one', 'two', 'three']) sent.push((await send(a, conv.id, t)).body.message);
    const meConv = (await b.get(`/v1/conversations/${conv.id}`)).body.conversation;
    assert.ok(meConv.unread >= 3);
    const fetched = await b.get(`/v1/conversations/${conv.id}/messages?after=${sent[0].seq - 1}`);
    assert.deepEqual(fetched.body.messages.map((m) => m.seq), sent.map((m) => m.seq));
    assert.deepEqual(fetched.body.messages.map((m) => JSON.parse(Buffer.from(m.ciphertext, 'base64')).text), ['one', 'two', 'three']);
    sb = await openSocket(srv, b.token);
  });

  test('delivery and read receipts flow back to the sender', async () => {
    const m = (await send(a, conv.id, 'read me')).body.message;
    const r = await b.post(`/v1/conversations/${conv.id}/receipts`, { deliveredSeq: m.seq, readSeq: m.seq });
    assert.equal(r.body.readSeq, m.seq);
    const receipt = await sa.waitFor('receipt', (x) => x.accountId === b.id && x.readSeq === m.seq);
    assert.equal(receipt.deliveredSeq, m.seq);
    // Receipts never move backwards.
    const back = await b.post(`/v1/conversations/${conv.id}/receipts`, { readSeq: 1 });
    assert.equal(back.body.readSeq, m.seq);
  });

  test('hiding read receipts still records delivery', async () => {
    await b.patch('/v1/me/privacy', { readReceipts: false });
    const m = (await send(a, conv.id, 'private read')).body.message;
    await b.post(`/v1/conversations/${conv.id}/receipts`, { readSeq: m.seq });
    const receipt = await sa.waitFor('receipt', (x) => x.accountId === b.id && x.deliveredSeq === m.seq);
    assert.equal(receipt.readSeq, null);
    await b.patch('/v1/me/privacy', { readReceipts: true });
  });

  test('typing indicators are relayed to the other member only', async () => {
    sb.send({ type: 'typing', conversationId: conv.id, typing: true });
    const t = await sa.waitFor('typing', (x) => x.accountId === b.id);
    assert.equal(t.typing, true);
  });

  test('delete for everyone removes the stored ciphertext', async () => {
    const m = (await send(a, conv.id, 'oops')).body.message;
    assert.equal((await b.del(`/v1/conversations/${conv.id}/messages/${m.id}`)).status, 403, 'cannot delete someone else\'s message');
    assert.equal((await a.del(`/v1/conversations/${conv.id}/messages/${m.id}`)).status, 200);
    await sb.waitFor('message.deleted', (x) => x.messageId === m.id);
    const list = await b.get(`/v1/conversations/${conv.id}/messages?after=${m.seq - 1}`);
    assert.equal(list.body.messages[0].ciphertext, null);
    assert.equal(list.body.messages[0].deleted, true);
  });

  test('disappearing messages are erased by the server when they expire', async () => {
    await a.patch(`/v1/conversations/${conv.id}`, { disappearSeconds: 300 });
    const m = (await send(a, conv.id, 'temporary')).body.message;
    assert.ok(m.expiresAt);
    srv.advance(301_000);
    const early = await b.get(`/v1/conversations/${conv.id}/messages?after=${m.seq - 1}`);
    assert.equal(early.body.messages[0].ciphertext, null, 'hidden on read even before the retention job runs');
    const stats = await srv.retention();
    assert.ok(stats.messagesExpired >= 1);
    const list = await b.get(`/v1/conversations/${conv.id}/messages?after=${m.seq - 1}`);
    assert.equal(list.body.messages[0].ciphertext, null);
    await a.patch(`/v1/conversations/${conv.id}`, { disappearSeconds: null });
  });

  test('pins, mute and archive', async () => {
    const m = (await send(a, conv.id, 'pin me')).body.message;
    assert.equal((await b.post(`/v1/conversations/${conv.id}/pins`, { messageId: m.id })).status, 200);
    assert.equal((await a.get(`/v1/conversations/${conv.id}/pins`)).body.pins[0].messageId, m.id);
    await b.patch(`/v1/conversations/${conv.id}/me`, { archived: true, mutedUntil: srv.clock.t + 3_600_000 });
    assert.equal((await b.get('/v1/conversations')).body.conversations.length, 0);
    assert.equal((await b.get('/v1/conversations?filter=archived')).body.conversations.length, 1);
    await b.patch(`/v1/conversations/${conv.id}/me`, { archived: false });
  });

  test('non-members cannot read, send or learn that a conversation exists', async () => {
    const c = await register(srv, 'carol');
    assert.equal((await c.get(`/v1/conversations/${conv.id}/messages`)).status, 404);
    assert.equal((await send(c, conv.id, 'intrude')).status, 404);
    assert.equal((await c.get(`/v1/conversations/${conv.id}`)).status, 404);
  });

  test('blocking stops messages in both directions', async () => {
    await b.post(`/v1/blocks/${a.id}`);
    assert.equal((await send(a, conv.id, 'still there?')).body.error.code, 'blocked');
    assert.equal((await send(b, conv.id, 'bye')).body.error.code, 'blocked');
    await b.del(`/v1/blocks/${a.id}`);
  });
});

describe('message requests from strangers', () => {
  let srv, a, s;
  before(async () => {
    srv = await startServer();
    a = await register(srv, 'quiet');
    s = await register(srv, 'stranger');
  });
  after(async () => { await srv.close(); });

  test('land in requests, are capped until accepted, and can be declined silently', async () => {
    const conv = (await s.post('/v1/conversations/direct', { accountId: a.id })).body.conversation;
    assert.equal(conv.members.find((m) => m.account.id === a.id).state, 'request');
    for (let i = 0; i < 3; i++) assert.equal((await send(s, conv.id, `hi ${i}`)).status, 201);
    assert.equal((await send(s, conv.id, 'hi again')).body.error.code, 'request_limit');
    assert.equal((await a.get('/v1/conversations')).body.conversations.length, 0);
    const reqs = await a.get('/v1/conversations?filter=requests');
    assert.equal(reqs.body.conversations.length, 1);
    assert.equal((await send(a, conv.id, 'reply')).body.error.code, 'accept_request_first');
    assert.equal((await a.post(`/v1/conversations/${conv.id}/accept`)).status, 200);
    assert.equal((await send(a, conv.id, 'welcome')).status, 201);
    assert.equal((await send(s, conv.id, 'thanks')).status, 201);
  });

  test('"connections only" refuses strangers outright', async () => {
    const b = await register(srv, 'closed');
    await b.patch('/v1/me/privacy', { dmPolicy: 'connections' });
    const res = await s.post('/v1/conversations/direct', { accountId: b.id });
    assert.equal(res.body.error.code, 'dm_not_allowed');
  });
});

describe('end-to-end encryption delivery rules', () => {
  let srv, a, b, conv;
  before(async () => {
    srv = await startServer({ allowDevPlaintext: false });
    a = await register(srv, 'mls_a');
    b = await register(srv, 'mls_b');
    await connectPair(a, b);
    conv = (await a.post('/v1/conversations/direct', { accountId: b.id })).body.conversation;
  });
  after(async () => { await srv.close(); });

  test('production servers refuse unencrypted development envelopes', async () => {
    const res = await send(a, conv.id, 'plain');
    assert.equal(res.status, 403);
    assert.equal(res.body.error.code, 'encryption_required');
  });

  test('accepts MLS ciphertext and orders commits: one per epoch', async () => {
    const ct = b64('opaque-mls-bytes');
    const app = await a.post(`/v1/conversations/${conv.id}/messages`, { clientMsgId: cmid(), scheme: 'mls', kind: 'application', epoch: 0, ciphertext: ct });
    assert.equal(app.status, 201);
    const c1 = await a.post(`/v1/conversations/${conv.id}/messages`, { clientMsgId: cmid(), scheme: 'mls', kind: 'commit', epoch: 0, ciphertext: ct });
    assert.equal(c1.status, 201);
    const c2 = await b.post(`/v1/conversations/${conv.id}/messages`, { clientMsgId: cmid(), scheme: 'mls', kind: 'commit', epoch: 0, ciphertext: ct });
    assert.equal(c2.status, 409);
    assert.equal(c2.body.error.code, 'stale_epoch');
    assert.equal(c2.body.error.details.currentEpoch, 1);
    const c3 = await b.post(`/v1/conversations/${conv.id}/messages`, { clientMsgId: cmid(), scheme: 'mls', kind: 'commit', epoch: 1, ciphertext: ct });
    assert.equal(c3.status, 201);
  });

  test('key directory: identity keys, one-time KeyPackages and a last-resort package', async () => {
    const key = b64('x'.repeat(40));
    assert.equal((await b.post('/v1/devices/current/key-packages', { keyPackages: [{ ref: 'ref-00001', data: b64('kp') }] })).body.error.code, 'identity_missing');
    await b.put('/v1/devices/current/identity', { signatureKey: key });
    const up = await b.post('/v1/devices/current/key-packages', {
      keyPackages: [{ ref: 'ref-00001', data: b64('kp1') }, { ref: 'ref-00002', data: b64('kp2') }],
      lastResort: { ref: 'ref-last-1', data: b64('kplast') },
    });
    assert.equal(up.body.available, 2);
    const claims = [];
    for (let i = 0; i < 3; i++) claims.push((await a.post('/v1/key-packages/claim', { accountIds: [b.id] })).body.devices[0]);
    assert.deepEqual(claims.map((c) => Buffer.from(c.keyPackage.data, 'base64').toString()), ['kp1', 'kp2', 'kplast']);
    assert.equal(claims[0].identityKey, key);
    assert.equal((await b.get('/v1/devices/current/key-packages/count')).body.available, 0);
    const devices = await a.get(`/v1/accounts/${b.id}/devices`);
    assert.equal(devices.body.devices[0].identityKey, key);
  });

  test('Welcome messages reach only member devices', async () => {
    const res = await a.post(`/v1/conversations/${conv.id}/welcome`, { recipients: [{ deviceId: b.deviceId, payload: b64('welcome') }] });
    assert.equal(res.body.delivered, 1);
    const inbox = await b.get('/v1/devices/current/inbox');
    assert.equal(inbox.body.items[0].kind, 'welcome');
    await b.post('/v1/devices/current/inbox/ack', { ids: [inbox.body.items[0].id] });
    assert.equal((await b.get('/v1/devices/current/inbox')).body.items.length, 0);
    const c = await register(srv, 'mls_c');
    const bad = await a.post(`/v1/conversations/${conv.id}/welcome`, { recipients: [{ deviceId: c.deviceId, payload: b64('nope') }] });
    assert.equal(bad.status, 403);
  });
});

describe('group chats', () => {
  let srv, owner, m1, m2, outsider, group;
  before(async () => {
    srv = await startServer();
    owner = await register(srv, 'gowner');
    m1 = await register(srv, 'gmember1');
    m2 = await register(srv, 'gmember2');
    outsider = await register(srv, 'goutsider');
    await connectPair(owner, m1);
    await connectPair(owner, m2);
    group = (await owner.post('/v1/conversations/group', { title: 'Book club', memberIds: [m1.id, m2.id, outsider.id] })).body.conversation;
  });
  after(async () => { await srv.close(); });

  test('non-connections are invited through requests, connections join directly', () => {
    const state = (id) => group.members.find((m) => m.account.id === id)?.state;
    assert.equal(state(m1.id), 'active');
    assert.equal(state(outsider.id), 'request');
    assert.equal(group.members.find((m) => m.account.id === owner.id).role, 'owner');
  });

  test('permissions are enforced by the server, not the UI', async () => {
    assert.equal((await m1.patch(`/v1/conversations/${group.id}`, { title: 'Hijacked' })).status, 403);
    assert.equal((await m1.post(`/v1/conversations/${group.id}/members`, { accountIds: [outsider.id] })).status, 403);
    assert.equal((await m1.patch(`/v1/conversations/${group.id}`, { whoCanSend: 'all' })).status, 403);
    assert.equal((await m1.del(`/v1/conversations/${group.id}/members/${m2.id}`)).status, 403);
    assert.equal((await m1.patch(`/v1/conversations/${group.id}/members/${m2.id}`, { role: 'admin' })).status, 403);

    assert.equal((await owner.patch(`/v1/conversations/${group.id}`, { whoCanSend: 'admins' })).status, 200);
    assert.equal((await send(m1, group.id, 'can I talk?')).body.error.code, 'announcement_only');
    assert.equal((await send(owner, group.id, 'Announcement')).status, 201);
    await owner.patch(`/v1/conversations/${group.id}`, { whoCanSend: 'all' });

    assert.equal((await owner.patch(`/v1/conversations/${group.id}/members/${m1.id}`, { role: 'admin' })).status, 200);
    assert.equal((await m1.patch(`/v1/conversations/${group.id}`, { title: 'Book club ✦' })).status, 200);
  });

  test('removed members stop receiving new messages', async () => {
    const before = (await send(owner, group.id, 'before removal')).body.message;
    assert.equal((await m1.del(`/v1/conversations/${group.id}/members/${m2.id}`)).status, 200, 'admins can remove members');
    await send(owner, group.id, 'after removal');
    assert.equal((await m2.get(`/v1/conversations/${group.id}/messages?after=${before.seq}`)).status, 404);
  });

  test('invite links expire, can be revoked and respect max uses', async () => {
    const inv = (await owner.post(`/v1/conversations/${group.id}/invites`, { expiresInHours: 1, maxUses: 1 })).body;
    const newbie = await register(srv, 'gnewbie');
    const preview = await newbie.get(`/v1/invites/${inv.token}`);
    assert.equal(preview.body.title, 'Book club ✦');
    assert.equal((await newbie.post(`/v1/invites/${inv.token}/accept`)).status, 200);
    const late = await register(srv, 'glate');
    assert.equal((await late.post(`/v1/invites/${inv.token}/accept`)).body.error.code, 'invite_used_up');

    const inv2 = (await owner.post(`/v1/conversations/${group.id}/invites`, { expiresInHours: 1 })).body;
    srv.advance(2 * 3_600_000);
    assert.equal((await late.post(`/v1/invites/${inv2.token}/accept`)).body.error.code, 'invite_expired');
    const inv3 = (await owner.post(`/v1/conversations/${group.id}/invites`, {})).body;
    await owner.del(`/v1/invites/by-id/${inv3.inviteId}`);
    assert.equal((await late.post(`/v1/invites/${inv3.token}/accept`)).status, 404);
    assert.equal((await m2.post(`/v1/invites/${inv3.token}/accept`)).status, 404);
  });

  test('a removed member cannot rejoin through an invite link', async () => {
    const inv = (await owner.post(`/v1/conversations/${group.id}/invites`, {})).body;
    assert.equal((await m2.post(`/v1/invites/${inv.token}/accept`)).body.error.code, 'removed');
  });

  test('ownership passes on when the owner leaves', async () => {
    assert.equal((await owner.del(`/v1/conversations/${group.id}/members/${owner.id}`)).status, 200);
    const g = (await m1.get(`/v1/conversations/${group.id}`)).body.conversation;
    assert.equal(g.members.find((m) => m.account.id === m1.id).role, 'owner');
  });
});

describe('WebSocket protocol', () => {
  let srv, u;
  before(async () => {
    srv = await startServer();
    u = await register(srv, 'socketeer');
  });
  after(async () => { await srv.close(); });

  test('rejects bad tokens and closes revoked sessions', async () => {
    await assert.rejects(openSocket(srv, 'x'.repeat(43)), /4003/);
    const s = await openSocket(srv, u.token);
    s.send({ type: 'ping' });
    await sleep(50);
    assert.ok(s.events.some((e) => e.event === '_pong'));
    const closed = new Promise((r) => s.ws.addEventListener('close', (e) => r(e.code)));
    await u.post('/v1/auth/logout');
    assert.equal(await closed, 4003);
  });

  test('rejects a bad upgrade request', async () => {
    const res = await call(srv.base, 'GET', '/v1/ws');
    assert.equal(res.status, 404);
  });
});
