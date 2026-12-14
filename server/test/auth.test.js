import { test, describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { startServer, call, register, User } from './helpers/harness.js';
import { SoftAuthenticator } from './helpers/softauthn.js';
import { EPISTO_ID_RE, normalizeEpistoId, newEpistoId } from '../src/lib/security.js';
import { decodeCbor } from '../src/lib/cbor.js';
import { cbor } from './helpers/softauthn.js';

describe('passkey registration and sign-in', () => {
  let srv;
  before(async () => { srv = await startServer(); });
  after(async () => { await srv.close(); });

  test('registers with a passkey: no phone number, permanent Episto ID, recovery codes shown once', async () => {
    const u = await register(srv, 'harry', { displayName: 'Harry' });
    assert.match(u.account.epistoId, EPISTO_ID_RE);
    assert.equal(u.account.username, 'harry');
    assert.equal(u.recoveryCodes.length, 10);
    const me = await u.get('/v1/me');
    assert.equal(me.status, 200);
    assert.equal(me.body.account.displayName, 'Harry');
    assert.equal(me.body.privacy.dmPolicy, 'requests', 'strangers land in message requests by default');
    const codes = await u.get('/v1/auth/recovery-codes');
    assert.deepEqual(codes.body, { total: 10, remaining: 10 });
  });

  test('rejects taken, look-alike and reserved usernames', async () => {
    const check = async (name) => (await call(srv.base, 'GET', `/v1/usernames/${encodeURIComponent(name)}/available`)).body;
    assert.equal((await check('harry')).reason, 'taken');
    assert.equal((await check('har.ry')).reason, 'taken', 'separators fold');
    assert.equal((await check('HARRY_')).reason, 'taken', 'case and underscores fold');
    assert.equal((await check('admin')).reason, 'reserved');
    assert.equal((await check('episto_team')).reason, 'reserved');
    assert.equal((await check('a')).reason, 'too_short');
    assert.equal((await check('bad name!')).reason, 'invalid_characters');
    assert.equal((await check('harriet')).available, true);
  });

  test('signs in with a discoverable passkey and creates a new session', async () => {
    const auth = new SoftAuthenticator({ origin: 'http://localhost' });
    const u = await register(srv, 'mira', { authenticator: auth });
    const opts = await call(srv.base, 'POST', '/v1/auth/login/options', { body: {} });
    assert.equal(opts.body.publicKey.userVerification, 'required');
    const assertion = auth.authenticate(opts.body.publicKey);
    const res = await call(srv.base, 'POST', '/v1/auth/login/verify', { body: { credential: assertion, deviceName: 'tablet', platform: 'android' } });
    assert.equal(res.status, 200, JSON.stringify(res.body));
    assert.equal(res.body.account.id, u.id);
    assert.notEqual(res.body.token, u.token);
    const sessions = await u.get('/v1/sessions');
    assert.equal(sessions.body.sessions.length, 2);
  });

  test('accepts the Android app origin (apk-key-hash)', async () => {
    const auth = new SoftAuthenticator({ origin: 'android:apk-key-hash:TEST' });
    const u = await register(srv, 'droid', { authenticator: auth });
    assert.ok(u.token);
  });

  test('rejects replayed, expired, wrong-origin, wrong-RP, unverified and forged ceremonies', async () => {
    const auth = new SoftAuthenticator({ origin: 'http://localhost' });
    await register(srv, 'secure', { authenticator: auth });
    const login = async (mutate) => {
      const opts = await call(srv.base, 'POST', '/v1/auth/login/options', { body: {} });
      const cred = mutate(opts.body.publicKey);
      return call(srv.base, 'POST', '/v1/auth/login/verify', { body: { credential: cred } });
    };

    // Replay: the same assertion twice.
    const opts = await call(srv.base, 'POST', '/v1/auth/login/options', { body: {} });
    const cred = auth.authenticate(opts.body.publicKey);
    assert.equal((await call(srv.base, 'POST', '/v1/auth/login/verify', { body: { credential: cred } })).status, 200);
    const replay = await call(srv.base, 'POST', '/v1/auth/login/verify', { body: { credential: cred } });
    assert.equal(replay.body.error.code, 'challenge_used');

    // Expired challenge.
    const old = await call(srv.base, 'POST', '/v1/auth/login/options', { body: {} });
    srv.advance(6 * 60_000);
    const late = await call(srv.base, 'POST', '/v1/auth/login/verify', { body: { credential: auth.authenticate(old.body.publicKey) } });
    assert.equal(late.body.error.code, 'challenge_expired');

    assert.equal((await login((pk) => auth.authenticate(pk, { clientDataOverrides: { origin: 'https://evil.example' } }))).body.error.code, 'origin_not_allowed');
    assert.equal((await login((pk) => auth.authenticate(pk, { clientDataOverrides: { type: 'webauthn.create' } }))).body.error.code, 'wrong_type');
    assert.equal((await login((pk) => auth.authenticate(pk, { clientDataOverrides: { crossOrigin: true } }))).body.error.code, 'cross_origin');
    assert.equal((await login((pk) => auth.authenticate(pk, { tamper: true }))).body.error.code, 'bad_signature');
    assert.equal((await login((pk) => auth.authenticate(pk, { userHandle: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' }))).body.error.code, 'user_handle_mismatch');

    auth.flags.uv = false;
    assert.equal((await login((pk) => auth.authenticate(pk))).body.error.code, 'user_not_verified');
    auth.flags.uv = true;

    // Wrong RP ID at registration.
    const reg = await call(srv.base, 'POST', '/v1/auth/register/options', { body: { username: 'wrongrp', displayName: 'x' } });
    const bad = new SoftAuthenticator({ origin: 'http://localhost' }).register(reg.body.publicKey, { rpIdOverride: 'evil.example' });
    const res = await call(srv.base, 'POST', '/v1/auth/register/verify', { body: { credential: bad } });
    assert.equal(res.body.error.code, 'rp_id_mismatch');
  });

  test('detects a cloned authenticator through the signature counter', async () => {
    const auth = new SoftAuthenticator({ origin: 'http://localhost', synced: false });
    await register(srv, 'counter');
    const u = await register(srv, 'counter2', { authenticator: auth });
    const first = await call(srv.base, 'POST', '/v1/auth/login/options', { body: {} });
    assert.equal((await call(srv.base, 'POST', '/v1/auth/login/verify', { body: { credential: auth.authenticate(first.body.publicKey, { signCount: 5 }) } })).status, 200);
    const second = await call(srv.base, 'POST', '/v1/auth/login/options', { body: {} });
    const res = await call(srv.base, 'POST', '/v1/auth/login/verify', { body: { credential: auth.authenticate(second.body.publicKey, { signCount: 5 }) } });
    assert.equal(res.body.error.code, 'counter_regression');
    const events = await u.get('/v1/security/events');
    assert.ok(events.body.events.some((e) => e.kind === 'login_failed'));
  });

  test('manages multiple passkeys and refuses to remove the last one', async () => {
    const u = await register(srv, 'keys');
    const list1 = await u.get('/v1/auth/passkeys');
    assert.equal((await u.del(`/v1/auth/passkeys/${list1.body.passkeys[0].id}`)).body.error.code, 'last_passkey');
    const opts = await u.post('/v1/auth/passkeys/options');
    assert.equal(opts.body.publicKey.excludeCredentials.length, 1);
    const cred = u.authenticator.register(opts.body.publicKey);
    assert.equal((await u.post('/v1/auth/passkeys/verify', { credential: cred, name: 'Work phone' })).status, 201);
    const list2 = await u.get('/v1/auth/passkeys');
    assert.equal(list2.body.passkeys.length, 2);
    assert.equal((await u.del(`/v1/auth/passkeys/${list1.body.passkeys[0].id}`)).status, 200);
  });

  test('revoking a session or device invalidates its token immediately', async () => {
    const auth = new SoftAuthenticator({ origin: 'http://localhost' });
    const u = await register(srv, 'revoker', { authenticator: auth });
    const opts = await call(srv.base, 'POST', '/v1/auth/login/options', { body: {} });
    const second = await call(srv.base, 'POST', '/v1/auth/login/verify', { body: { credential: auth.authenticate(opts.body.publicKey) } });
    const other = new User(srv, { ...second.body, authenticator: auth });
    assert.equal((await other.get('/v1/me')).status, 200);
    const sessions = await u.get('/v1/sessions');
    const target = sessions.body.sessions.find((s) => !s.current);
    assert.equal((await u.del(`/v1/sessions/${target.id}`)).status, 200);
    assert.equal((await other.get('/v1/me')).status, 401);

    const opts2 = await call(srv.base, 'POST', '/v1/auth/login/options', { body: {} });
    const third = await call(srv.base, 'POST', '/v1/auth/login/verify', { body: { credential: auth.authenticate(opts2.body.publicKey) } });
    const t = new User(srv, { ...third.body, authenticator: auth });
    assert.equal((await u.del(`/v1/devices/${third.body.deviceId}`)).status, 200);
    assert.equal((await t.get('/v1/me')).status, 401);

    assert.equal((await u.post('/v1/auth/logout')).status, 200);
    assert.equal((await u.get('/v1/me')).status, 401);
  });

  test('recovery codes give a restricted session that can only add a passkey', async () => {
    const u = await register(srv, 'lostphone');
    const code = u.recoveryCodes[0];
    const wrong = await call(srv.base, 'POST', '/v1/auth/recovery', { body: { username: 'lostphone', code: 'AAAAA-BBBBB' } });
    assert.equal(wrong.status, 401);
    const rec = await call(srv.base, 'POST', '/v1/auth/recovery', { body: { username: 'lostphone', code: code.toLowerCase() } });
    assert.equal(rec.status, 200, JSON.stringify(rec.body));
    assert.equal(rec.body.scope, 'recovery');
    const r = new User(srv, { ...rec.body, account: { id: u.id } });
    assert.equal((await r.get('/v1/conversations')).body.error.code, 'recovery_incomplete');
    assert.equal((await r.get('/v1/me')).status, 200);

    const fresh = new SoftAuthenticator({ origin: 'http://localhost' });
    const opts = await r.post('/v1/auth/passkeys/options');
    const done = await r.post('/v1/auth/passkeys/verify', { credential: fresh.register(opts.body.publicKey) });
    assert.equal(done.status, 201);
    assert.equal(done.body.sessionUpgraded, true);
    assert.equal(done.body.recoveryCodes.length, 10, 'a fresh set replaces the old codes');
    assert.equal((await r.get('/v1/conversations')).status, 200);

    const reuse = await call(srv.base, 'POST', '/v1/auth/recovery', { body: { username: 'lostphone', code } });
    assert.equal(reuse.status, 401, 'old codes no longer work');
  });

  test('username changes keep the Episto ID and hold the old name against impersonation', async () => {
    const u = await register(srv, 'original');
    const eid = u.account.epistoId;
    const changed = await u.post('/v1/me/username', { username: 'renamed' });
    assert.equal(changed.status, 200);
    assert.equal(changed.body.account.username, 'renamed');
    assert.equal(changed.body.account.epistoId, eid);
    const again = await u.post('/v1/me/username', { username: 'renamed2' });
    assert.equal(again.body.error.code, 'username_cooldown');
    const opts = await call(srv.base, 'POST', '/v1/auth/register/options', { body: { username: 'original', displayName: 'Impostor' } });
    assert.equal(opts.status, 409);
    assert.equal(opts.body.error.details.reason, 'held');
    srv.advance(15 * 86_400_000);
    await srv.retention();
    const later = await call(srv.base, 'POST', '/v1/auth/register/options', { body: { username: 'original', displayName: 'New person' } });
    assert.equal(later.status, 200, 'released after the hold period');
  });

  test('protected routes require authentication', async () => {
    assert.equal((await call(srv.base, 'GET', '/v1/me')).status, 401);
    assert.equal((await call(srv.base, 'GET', '/v1/me', { token: 'not-a-real-token-but-long-enough' })).status, 401);
  });
});

describe('identifiers and CBOR', () => {
  test('Episto IDs are well-formed and normalise common misreadings', () => {
    for (let i = 0; i < 200; i++) assert.match(newEpistoId(), EPISTO_ID_RE);
    assert.equal(normalizeEpistoId('epi-82k9-x7p4'), 'EPI-82K9-X7P4');
    assert.equal(normalizeEpistoId('EPI82K9X7P4'), 'EPI-82K9-X7P4');
    assert.equal(normalizeEpistoId('EPI-82K9-X7PO'), 'EPI-82K9-X7P0', 'O reads as zero');
    assert.equal(normalizeEpistoId('EPI-82K9-X7PU'), null, 'U is not in the alphabet');
    assert.equal(normalizeEpistoId('hello'), null);
  });

  test('CBOR round-trips and rejects malformed input', () => {
    const v = decodeCbor(cbor(new Map([[1, 2], [-1, Buffer.from([1, 2])], ['k', ['a', 3]]])));
    assert.equal(v.get(1), 2);
    assert.deepEqual([...v.get(-1)], [1, 2]);
    assert.deepEqual(v.get('k'), ['a', 3]);
    assert.throws(() => decodeCbor(Buffer.from([0x5f])), /indefinite/);
    assert.throws(() => decodeCbor(Buffer.from([0x43, 1])), /unexpected end/);
    assert.throws(() => decodeCbor(Buffer.concat([cbor(1), Buffer.from([0])])), /trailing/);
  });
});
