import { test, describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { startServer, registerWithDeviceKey, connectPair, call } from './helpers/harness.js';

const upload = (srv, user, convId, bytes, { once = false } = {}) => call(
  srv.base, 'POST', `/v1/media?purpose=message&conversationId=${encodeURIComponent(convId)}${once ? '&once=1' : ''}`,
  { token: user.token, raw: bytes, headers: { 'content-type': 'application/octet-stream' } },
);
const download = (srv, user, id) => call(srv.base, 'GET', `/v1/media/${id}`, { token: user.token });

describe('chat attachments through the server', () => {
  let srv;
  let a;
  let b;
  let stranger;
  let conv;
  before(async () => {
    srv = await startServer();
    a = await registerWithDeviceKey(srv, 'att_ann');
    b = await registerWithDeviceKey(srv, 'att_ben');
    stranger = await registerWithDeviceKey(srv, 'att_eve');
    await connectPair(a, b);
    conv = (await a.post('/v1/conversations/direct', { accountId: b.id })).body.conversation;
  });
  after(async () => { await srv.close(); });

  test('a member uploads; the other member downloads the same bytes; others cannot', async () => {
    // Larger than one Durable Object storage part (1 MB) to cover reassembly.
    const bytes = crypto.randomBytes(1024 * 1024 + 12345);
    const up = await upload(srv, a, conv.id, bytes);
    assert.equal(up.status, 201, JSON.stringify(up.body));
    assert.equal(up.body.media.size, bytes.length);
    assert.equal(up.body.media.sha256, crypto.createHash('sha256').update(bytes).digest('hex'));
    const got = await download(srv, b, up.body.media.id);
    assert.equal(got.status, 200);
    assert.equal(got.headers.get('content-type'), 'application/octet-stream');
    assert.equal(Number(got.headers.get('content-length')), bytes.length);
    assert.ok(Buffer.compare(got.body, bytes) === 0, 'identical bytes');
    assert.equal((await download(srv, stranger, up.body.media.id)).status, 404);
    assert.equal((await call(srv.base, 'GET', `/v1/media/${up.body.media.id}`)).status, 401);
  });

  test('only active members can upload to a conversation', async () => {
    const r = await upload(srv, stranger, conv.id, Buffer.from('nope'));
    assert.equal(r.status, 404);
  });

  test('view once: each other member downloads it one time; it is deleted once all have', async () => {
    const bytes = crypto.randomBytes(5000);
    const up = await upload(srv, a, conv.id, bytes, { once: true });
    assert.equal(up.status, 201);
    assert.equal(up.body.media.once, true);
    const id = up.body.media.id;
    assert.equal((await download(srv, b, id)).status, 200);
    const again = await download(srv, b, id);
    assert.equal(again.status, 410);
    assert.equal(again.body.error.code, 'view_once_used');
    assert.equal((await download(srv, a, id)).status, 200, 'the sender still has it until everyone opened it');
    const stats = await srv.retention();
    assert.equal(stats.viewOncePurged, 1);
    assert.equal((await download(srv, a, id)).status, 404, 'gone from the server');
  });

  test('a normal attachment stays until its 30 days are up', async () => {
    const up = await upload(srv, a, conv.id, crypto.randomBytes(100));
    await srv.retention();
    assert.equal((await download(srv, b, up.body.media.id)).status, 200);
    srv.advance(31 * 86_400_000);
    await srv.retention();
    assert.equal((await download(srv, b, up.body.media.id)).status, 404);
  });
});

describe('upload size limit', () => {
  let srv;
  before(async () => { srv = await startServer({ maxUploadBytes: 2048 }); });
  after(async () => { await srv.close(); });

  test('larger files are refused before they are stored', async () => {
    const a = await registerWithDeviceKey(srv, 'big_ann');
    const b = await registerWithDeviceKey(srv, 'big_ben');
    await connectPair(a, b);
    const conv = (await a.post('/v1/conversations/direct', { accountId: b.id })).body.conversation;
    assert.equal((await upload(srv, a, conv.id, crypto.randomBytes(2048))).status, 201);
    const big = await upload(srv, a, conv.id, crypto.randomBytes(2049));
    assert.equal(big.status, 413);
  });
});
