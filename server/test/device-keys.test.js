import { test, describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { startServer, call, register, registerWithDeviceKey, newDeviceKey, connectPair, User, b64, cmid, workerMode } from './helpers/harness.js';
import { SoftAuthenticator } from './helpers/softauthn.js';
import { EPISTO_ID_RE } from '../src/lib/security.js';
import { VERSION } from '../src/version.js';

describe('device keys (phones that cannot make a passkey)', () => {
  let srv;
  before(async () => { srv = await startServer(); });
  after(async () => { await srv.close(); });

  test('signs up with a device key: same account rules, recovery codes, a working session', async () => {
    const u = await registerWithDeviceKey(srv, 'nopasskey', { displayName: 'No Passkey' });
    assert.match(u.account.epistoId, EPISTO_ID_RE);
    assert.equal(u.recoveryCodes.length, 10);
    assert.equal((await u.get('/v1/me')).body.account.displayName, 'No Passkey');
    assert.equal((await u.get('/v1/auth/passkeys')).body.passkeys.length, 0);
    const taken = await call(srv.base, 'POST', '/v1/auth/device/register', {
      body: { username: 'no_passkey', displayName: 'x', deviceKey: newDeviceKey() },
    });
    assert.equal(taken.status, 409, 'look-alike usernames are refused as with passkeys');
  });

  test('refuses malformed and reused keys', async () => {
    for (const deviceKey of [undefined, '', 'short', 'x'.repeat(43) + '=', 'a b'.repeat(15)]) {
      const r = await call(srv.base, 'POST', '/v1/auth/device/register', { body: { username: 'badkey', displayName: 'x', deviceKey } });
      assert.equal(r.status, 400, `key ${JSON.stringify(deviceKey)}`);
    }
    const key = newDeviceKey();
    await registerWithDeviceKey(srv, 'firstkey', { deviceKey: key });
    const again = await call(srv.base, 'POST', '/v1/auth/device/register', { body: { username: 'secondkey', displayName: 'x', deviceKey: key } });
    assert.equal(again.status, 409);
    assert.equal(again.body.error.code, 'device_key_exists');
  });

  test('renews the session of its own device only, and stops once the device is revoked', async () => {
    const u = await registerWithDeviceKey(srv, 'renewer');
    const login = (deviceId, deviceKey) => call(srv.base, 'POST', '/v1/auth/device/login', { body: { deviceId, deviceKey } });
    const ok = await login(u.deviceId, u.deviceKey);
    assert.equal(ok.status, 200, JSON.stringify(ok.body));
    assert.equal(ok.body.deviceId, u.deviceId, 'no new device appears');
    assert.equal(ok.body.account.id, u.id);
    assert.notEqual(ok.body.token, u.token);
    assert.equal((await new User(srv, ok.body).get('/v1/me')).status, 200);

    assert.equal((await login(u.deviceId, newDeviceKey())).status, 401, 'wrong key');
    const other = await registerWithDeviceKey(srv, 'otherphone');
    assert.equal((await login(other.deviceId, u.deviceKey)).status, 401, 'a key works for its own device only');
    assert.equal((await login('nope', u.deviceKey)).status, 401);

    const devices = (await u.get('/v1/devices')).body.devices;
    assert.equal(devices.length, 1);
    assert.equal((await other.get('/v1/devices')).body.devices.length, 1);
    // Revoke from a second sign-in of the same account (a passkey added later).
    const auth = new SoftAuthenticator({ origin: 'http://localhost' });
    const opts = await u.post('/v1/auth/passkeys/options');
    assert.equal((await u.post('/v1/auth/passkeys/verify', { credential: auth.register(opts.body.publicKey) })).status, 201);
    const lo = await call(srv.base, 'POST', '/v1/auth/login/options', { body: {} });
    const viaPasskey = await call(srv.base, 'POST', '/v1/auth/login/verify', { body: { credential: auth.authenticate(lo.body.publicKey), deviceName: 'tablet' } });
    assert.equal(viaPasskey.status, 200);
    const tablet = new User(srv, viaPasskey.body);
    assert.equal((await tablet.del(`/v1/devices/${u.deviceId}`)).status, 200);
    assert.equal((await login(u.deviceId, u.deviceKey)).status, 401, 'revoked devices cannot sign in again');
  });

  test('a passkey account can add a device key to renew sessions quietly', async () => {
    const u = await register(srv, 'passkeyfirst');
    const key = newDeviceKey();
    assert.equal((await u.put('/v1/auth/device/key', { deviceKey: key })).status, 200);
    const again = await call(srv.base, 'POST', '/v1/auth/device/login', { body: { deviceId: u.deviceId, deviceKey: key } });
    assert.equal(again.status, 200);
    assert.equal(again.body.account.id, u.id);
    const taken = await registerWithDeviceKey(srv, 'keythief').catch((e) => e);
    assert.ok(taken instanceof User);
    const steal = await taken.put('/v1/auth/device/key', { deviceKey: key });
    assert.equal(steal.status, 409, "a key in use by another device can't be claimed");
  });

  test('recovery can finish with a device key on a phone without passkeys', async () => {
    const u = await registerWithDeviceKey(srv, 'lostkey');
    const rec = await call(srv.base, 'POST', '/v1/auth/recovery', { body: { username: 'lostkey', code: u.recoveryCodes[3] } });
    assert.equal(rec.status, 200);
    const r = new User(srv, { ...rec.body, account: { id: u.id } });
    assert.equal((await r.get('/v1/conversations')).body.error.code, 'recovery_incomplete');
    const key = newDeviceKey();
    const done = await r.put('/v1/auth/device/key', { deviceKey: key });
    assert.equal(done.status, 200, JSON.stringify(done.body));
    assert.equal(done.body.sessionUpgraded, true);
    assert.equal(done.body.recoveryCodes.length, 10);
    assert.equal((await r.get('/v1/conversations')).status, 200);
    const relog = await call(srv.base, 'POST', '/v1/auth/device/login', { body: { deviceId: r.deviceId, deviceKey: key } });
    assert.equal(relog.status, 200);
    const old = await call(srv.base, 'POST', '/v1/auth/recovery', { body: { username: 'lostkey', code: u.recoveryCodes[4] } });
    assert.equal(old.status, 401, 'the old recovery codes were replaced');
  });

  test('device-key accounts chat like any other', async () => {
    const a = await registerWithDeviceKey(srv, 'dk_ann');
    const b = await registerWithDeviceKey(srv, 'dk_ben');
    await connectPair(a, b);
    const conv = (await a.post('/v1/conversations/direct', { accountId: b.id })).body.conversation;
    const sent = await a.post(`/v1/conversations/${conv.id}/messages`, {
      clientMsgId: cmid(), kind: 'application', scheme: 'dev-plain-v0', ciphertext: b64(JSON.stringify({ text: 'hi' })),
    });
    assert.equal(sent.status, 201, JSON.stringify(sent.body));
    const got = await b.get(`/v1/conversations/${conv.id}/messages`);
    assert.equal(got.body.messages.length, 1);
  });

  test('account deletion removes the device key with the account', async () => {
    const u = await registerWithDeviceKey(srv, 'leaving');
    assert.equal((await u.post('/v1/me/delete', { confirmUsername: 'leaving' })).status, 200);
    const relog = await call(srv.base, 'POST', '/v1/auth/device/login', { body: { deviceId: u.deviceId, deviceKey: u.deviceKey } });
    assert.equal(relog.status, 401);
  });
});

describe('device keys switched off', () => {
  let srv;
  before(async () => { srv = await startServer({ allowDeviceKeys: false }); });
  after(async () => { await srv.close(); });

  test('the server only accepts passkeys', async () => {
    const r = await call(srv.base, 'POST', '/v1/auth/device/register', { body: { username: 'nokeys', displayName: 'x', deviceKey: newDeviceKey() } });
    assert.equal(r.status, 403);
    assert.equal(r.body.error.code, 'device_keys_disabled');
  });
});

test('the Cloudflare database enforces foreign keys (account deletion cascades)', { skip: !workerMode && 'Cloudflare only' }, async () => {
  const srv = await startServer();
  const info = await srv.info();
  assert.equal(info.foreignKeys, true);
});

test('version.js matches package.json', () => {
  const pkg = JSON.parse(fs.readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
  assert.equal(VERSION, pkg.version);
});
