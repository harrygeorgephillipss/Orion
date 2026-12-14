import { test, describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { startServer, register, connectPair, openSocket, call, b64, cmid, workerMode } from './helpers/harness.js';
import { verifyJwtHS256 } from '../src/lib/jwt.js';
import { RING_TIMEOUT_MS } from '../src/features/calls.js';
import { loadConfig } from '../src/config.js';

const html = (res) => res.body.toString('utf8');
const send = (u, convId, text) =>
  u.post(`/v1/conversations/${convId}/messages`, { clientMsgId: cmid(), scheme: 'dev-plain-v0', ciphertext: b64(JSON.stringify({ text })) });

describe('web pages and invitation links', () => {
  let srv, harry;
  before(async () => {
    srv = await startServer();
    harry = await register(srv, 'harry');
  });
  after(async () => { await srv.close(); });

  test('the invitation link opens the app route the Android manifest declares', async () => {
    const inv = (await harry.get('/v1/me/invite')).body;
    assert.equal(inv.url, 'https://episto.test/u/harry');
    assert.equal(inv.deepLink, 'episto://open/u/harry');
    assert.match(inv.epistoId, /^EPI-[0-9A-Z]{4}-[0-9A-Z]{4}$/);
  });

  test('the landing page links into the app and has no scripts', async () => {
    const res = await call(srv.base, 'GET', '/u/harry');
    assert.equal(res.status, 200);
    assert.match(res.headers.get('content-type'), /^text\/html/);
    assert.doesNotMatch(res.headers.get('content-security-policy'), /script-src/);
    assert.match(html(res), /href="episto:\/\/open\/u\/harry"/);
    assert.doesNotMatch(html(res), /<script/i);
  });

  test('landing pages never reveal whether an account exists', async () => {
    const real = html(await call(srv.base, 'GET', '/u/harry')).replaceAll('harry', 'X');
    const fake = html(await call(srv.base, 'GET', '/u/nobodyhere')).replaceAll('nobodyhere', 'X');
    assert.equal(real, fake);
  });

  test('handles are validated and escaped; Episto IDs are normalised', async () => {
    const bad = await call(srv.base, 'GET', `/u/${encodeURIComponent('<script>x</script>')}`);
    assert.equal(bad.status, 404);
    assert.doesNotMatch(html(bad), /<script>x/);
    const id = await call(srv.base, 'GET', '/u/epi-82k9-x7p4');
    assert.equal(id.status, 200);
    assert.match(html(id), /episto:\/\/open\/u\/EPI-82K9-X7P4/);
  });

  test('the status page shows setup state outside production only', async () => {
    const page = html(await call(srv.base, 'GET', '/'));
    assert.match(page, /EPISTO server is running/);
    assert.match(page, /NOT end-to-end encrypted/, 'the development envelope is called out plainly');
    const prod = await startServer({ env: 'production', allowDevPlaintext: false });
    try {
      const p = html(await call(prod.base, 'GET', '/'));
      assert.match(p, /EPISTO server is running/);
      assert.doesNotMatch(p, /Passkeys for Android/);
    } finally {
      await prod.close();
    }
  });

  test('Digital Asset Links lists the app only once it is configured', async () => {
    assert.deepEqual((await call(srv.base, 'GET', '/.well-known/assetlinks.json')).body, []);
    const fp = 'AB:'.repeat(31) + 'AB';
    const s2 = await startServer({ androidPackage: 'app.episto', androidCertFingerprints: [fp] });
    try {
      const [stmt] = (await call(s2.base, 'GET', '/.well-known/assetlinks.json')).body;
      assert.ok(stmt.relation.includes('delegate_permission/common.get_login_creds'));
      assert.equal(stmt.target.package_name, 'app.episto');
      assert.deepEqual(stmt.target.sha256_cert_fingerprints, [fp]);
    } finally {
      await s2.close();
    }
  });
});

describe('EPISTO CONNECT call signalling', () => {
  const livekit = { url: 'wss://livekit.episto.test', apiKey: 'APItestkey', apiSecret: 'test-secret-with-enough-length-0123456789' };

  test('without LiveKit, calls ring but joining is refused honestly', async () => {
    const srv = await startServer();
    try {
      const a = await register(srv, 'caller');
      const b = await register(srv, 'callee');
      await connectPair(a, b);
      const conv = (await a.post('/v1/conversations/direct', { accountId: b.id })).body.conversation;
      const cfg = (await a.get('/v1/calls/config')).body;
      assert.equal(cfg.configured, false);
      assert.equal(cfg.endToEndEncrypted, false, 'calls are never advertised as end-to-end encrypted');
      const created = await a.post('/v1/calls', { conversationId: conv.id, kind: 'voice' });
      assert.equal(created.status, 201);
      assert.equal(created.body.mediaConfigured, false);
      const join = await b.post(`/v1/calls/${created.body.call.id}/join`);
      assert.equal(join.status, 503);
      assert.equal(join.body.error.code, 'calling_not_configured');
    } finally {
      await srv.close();
    }
  });

  describe('with LiveKit configured', () => {
    let srv, a, b, stranger, conv, sb;
    before(async () => {
      srv = await startServer({ livekit });
      a = await register(srv, 'ringer');
      b = await register(srv, 'answerer');
      stranger = await register(srv, 'unknowncaller');
      await connectPair(a, b);
      conv = (await a.post('/v1/conversations/direct', { accountId: b.id })).body.conversation;
      sb = await openSocket(srv, b.token);
    });
    after(async () => { sb.close(); await srv.close(); });

    test('ringing, joining with a short-lived room token, and ending', async () => {
      const created = (await a.post('/v1/calls', { conversationId: conv.id, kind: 'video' })).body;
      const ring = await sb.waitFor('call.incoming', (e) => e.callId === created.call.id);
      assert.equal(ring.kind, 'video');
      assert.equal(ring.from, a.id);

      const again = (await a.post('/v1/calls', { conversationId: conv.id, kind: 'video' })).body;
      assert.equal(again.existing, true, 'one live call per conversation');
      assert.equal(again.call.id, created.call.id);

      const join = await b.post(`/v1/calls/${created.call.id}/join`);
      assert.equal(join.status, 200);
      assert.equal(join.body.url, livekit.url);
      const claims = verifyJwtHS256(join.body.token, livekit.apiSecret);
      assert.ok(claims, 'token is signed with the LiveKit secret');
      assert.equal(claims.iss, livekit.apiKey);
      assert.equal(claims.sub, `${b.id}:${b.deviceId}`);
      assert.equal(claims.video.room, join.body.room);
      assert.equal(claims.video.roomJoin, true);
      assert.ok(claims.exp - claims.nbf <= 2 * 3600 + 10, 'tokens are short-lived');
      assert.equal(verifyJwtHS256(join.body.token, 'wrong-secret'), null);
      assert.equal(join.body.call.state, 'active');

      assert.equal((await stranger.post(`/v1/calls/${created.call.id}/join`)).status, 404, 'outsiders cannot join');

      assert.equal((await b.post(`/v1/calls/${created.call.id}/leave`)).status, 200);
      await sb.waitFor('call.ended', (e) => e.callId === created.call.id);
      const hist = (await a.get('/v1/calls/history')).body.calls;
      assert.equal(hist[0].id, created.call.id);
      assert.equal(hist[0].state, 'ended');
      assert.equal((await b.post(`/v1/calls/${created.call.id}/join`)).body.error.code, 'call_ended');
    });

    test('declining a one-to-one call ends it', async () => {
      const c = (await a.post('/v1/calls', { conversationId: conv.id, kind: 'voice' })).body.call;
      assert.equal((await b.post(`/v1/calls/${c.id}/decline`)).status, 200);
      const hist = (await b.get('/v1/calls/history')).body.calls.find((x) => x.id === c.id);
      assert.equal(hist.state, 'ended');
      assert.equal(hist.myState, 'declined');
    });

    test('unanswered calls become missed calls', async () => {
      const c = (await a.post('/v1/calls', { conversationId: conv.id, kind: 'voice' })).body.call;
      srv.advance(RING_TIMEOUT_MS + 1000);
      await srv.retention();
      const mine = (await b.get('/v1/calls/history')).body.calls.find((x) => x.id === c.id);
      assert.equal(mine.missed, true);
    });

    test('people who have not accepted a message request cannot be called', async () => {
      const req = (await stranger.post('/v1/conversations/direct', { accountId: a.id })).body.conversation;
      const res = await stranger.post('/v1/calls', { conversationId: req.id, kind: 'voice' });
      assert.equal(res.status, 403);
      assert.equal(res.body.error.code, 'call_not_allowed');
    });
  });
});

describe('export and account deletion', () => {
  let srv, leaver, friend, conv;
  before(async () => {
    srv = await startServer();
    leaver = await register(srv, 'leaver');
    friend = await register(srv, 'stayer');
    await connectPair(leaver, friend);
    conv = (await leaver.post('/v1/conversations/direct', { accountId: friend.id })).body.conversation;
    await send(leaver, conv.id, 'goodbye soon');
  });
  after(async () => { await srv.close(); });

  test('export includes account data and is honest about message encryption', async () => {
    const ex = (await leaver.get('/v1/me/export')).body;
    assert.equal(ex.format, 'episto-export-v1');
    assert.equal(ex.account.username, 'leaver');
    assert.equal(ex.connections.length, 1);
    assert.match(ex.note, /NOT end-to-end encrypted/, 'this server accepts the development envelope');
    assert.ok(!JSON.stringify(ex).includes(b64(JSON.stringify({ text: 'goodbye soon' }))), 'no message contents');
  });

  test('deletion needs the username typed out', async () => {
    const res = await leaver.post('/v1/me/delete', { confirmUsername: 'wrong' });
    assert.equal(res.status, 400);
    assert.equal(res.body.error.code, 'confirmation_required');
  });

  test('deleting removes the account, wipes sent messages and holds the username', async () => {
    assert.equal((await leaver.post('/v1/me/delete', { confirmUsername: '@leaver' })).body.deleted, true);
    assert.equal((await leaver.get('/v1/me')).status, 401, 'old sessions stop working');
    const msgs = (await friend.get(`/v1/conversations/${conv.id}/messages?after=0`)).body.messages;
    assert.ok(msgs.length >= 1);
    for (const m of msgs) {
      assert.equal(m.deleted, true);
      assert.equal(m.ciphertext, null);
    }
    const again = await call(srv.base, 'POST', '/v1/auth/register/options', { body: { username: 'leaver', displayName: 'Someone else' } });
    assert.equal(again.status, 409, 'nobody can take over a deleted username straight away');
  });
});

describe('configuration', () => {
  test('on Render, one fingerprint is enough to set up passkeys', () => {
    const c = loadConfig({
      RENDER_EXTERNAL_HOSTNAME: 'episto-x.onrender.com',
      RENDER_EXTERNAL_URL: 'https://episto-x.onrender.com',
      EPISTO_ANDROID_CERT_SHA256: 'ab'.repeat(32),
    });
    assert.equal(c.rpId, 'episto-x.onrender.com');
    assert.equal(c.publicUrl, 'https://episto-x.onrender.com');
    assert.equal(c.androidPackage, 'app.episto');
    assert.deepEqual(c.androidCertFingerprints, ['AB:'.repeat(31) + 'AB']);
    assert.deepEqual(c.origins, [
      'https://episto-x.onrender.com',
      'android:apk-key-hash:' + Buffer.alloc(32, 0xab).toString('base64url'),
    ]);
  });

  test('bad fingerprints and the development envelope in production are refused', () => {
    assert.throws(() => loadConfig({ EPISTO_ANDROID_CERT_SHA256: 'not-a-fingerprint' }));
    assert.throws(() => loadConfig({ NODE_ENV: 'production', EPISTO_ALLOW_DEV_PLAINTEXT: 'true' }));
  });

  test('forged X-Forwarded-For entries cannot dodge rate limits', { skip: workerMode && 'Node proxy settings; Cloudflare sets the address itself' }, async () => {
    const s = await startServer({ trustProxy: true, rateLimitScale: 0.05 });
    try {
      const hit = (xff) => call(s.base, 'GET', '/u/someone', { headers: { 'x-forwarded-for': xff } });
      for (let i = 0; i < 3; i++) assert.equal((await hit(`10.0.0.${i}, 203.0.113.9`)).status, 200);
      assert.equal((await hit('10.0.0.99, 203.0.113.9')).status, 429);
      assert.equal((await hit('203.0.113.10')).status, 200, 'other people are unaffected');
    } finally {
      await s.close();
    }
  });

  test('a client-IP header set by the proxy is used when configured', { skip: workerMode && 'Node proxy settings; Cloudflare sets the address itself' }, async () => {
    const s = await startServer({ clientIpHeader: 'true-client-ip', rateLimitScale: 0.05 });
    try {
      const hit = (ip) => call(s.base, 'GET', '/u/someone', { headers: { 'true-client-ip': ip, 'x-forwarded-for': '192.0.2.1' } });
      for (let i = 0; i < 3; i++) assert.equal((await hit('198.51.100.1')).status, 200);
      assert.equal((await hit('198.51.100.1')).status, 429);
      assert.equal((await hit('198.51.100.2')).status, 200);
    } finally {
      await s.close();
    }
  });
});
