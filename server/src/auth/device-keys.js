// Device keys: a random 256-bit secret that the app makes and keeps in the
// phone's Keystore-backed storage. The server stores only its SHA-256.
//
// Passkeys stay the main way in. A device key covers what a passkey can't:
//  - signing up on a phone that can't save a passkey (no Google account or
//    screen lock, no Google Play services, or a passkey service that fails);
//  - renewing this phone's session without asking for the passkey again;
//  - finishing account recovery (with a recovery code) on a phone like that.
//
// It is not derived from the hardware or any phone identifier: it is a
// credential, like a refresh token, that proves possession of this
// installation of the app. It does not check who is holding the phone (the
// app lock does that), and it is gone if the app is uninstalled; recovery
// codes bring the account back. It only ever signs in the device it was
// registered for, and revoking that device revokes the key.
import { createDevice, createSession, securityEvent } from './sessions.js';
import { randomId, sha256b64url, timingSafeEqualStr } from '../lib/security.js';
import { badRequest, conflict, forbidden, unauthorized } from '../lib/errors.js';
import { str } from '../lib/validate.js';
import {
  usernameAvailability, createAccount, accountSummary, issueRecoveryCodes, AUTH_RATE, REGISTER_RATE,
} from './routes.js';

// 32 random bytes as unpadded base64url.
const KEY_RE = /^[A-Za-z0-9_-]{43}$/;

function keyHash(body) {
  const key = body?.deviceKey;
  if (typeof key !== 'string' || !KEY_RE.test(key)) {
    throw badRequest('invalid_field', 'deviceKey must be 32 random bytes in base64url', { field: 'deviceKey' });
  }
  return sha256b64url(key);
}

export function registerDeviceKeyRoutes(router, { db, config }) {
  const enabled = () => {
    if (!config.allowDeviceKeys) throw forbidden('This server only accepts passkeys', 'device_keys_disabled');
  };

  // Sign up without a passkey.
  router.post('/v1/auth/device/register', (ctx) => {
    enabled();
    const displayName = str(ctx.body, 'displayName', { min: 1, max: 50 });
    const hash = keyHash(ctx.body);
    return db.tx(() => {
      const check = usernameAvailability(db, ctx.body?.username, { now: ctx.now });
      if (!check.available) throw conflict('username_unavailable', 'That username is not available', { reason: check.reason });
      if (db.one('SELECT 1 FROM devices WHERE key_hash = ?', hash)) throw conflict('device_key_exists', 'Make a new device key');
      const accountId = createAccount(db, { username: check.username, displayName, userHandle: randomId(32), now: ctx.now });
      const deviceId = createDevice(db, { accountId, name: ctx.body?.deviceName, platform: ctx.body?.platform, now: ctx.now });
      db.run('UPDATE devices SET key_hash = ? WHERE id = ?', hash, deviceId);
      const session = createSession(db, { accountId, deviceId, ttlMs: config.sessionTtlMs, now: ctx.now });
      const recoveryCodes = issueRecoveryCodes(db, accountId, ctx.now);
      securityEvent(db, accountId, 'account_created', { deviceId, method: 'device_key' }, ctx.now);
      return {
        status: 201,
        body: { token: session.token, expiresAt: session.expiresAt, deviceId, account: accountSummary(db, accountId), recoveryCodes },
      };
    });
  }, { auth: false, rate: REGISTER_RATE });

  // A new session for the device the key belongs to.
  router.post('/v1/auth/device/login', (ctx) => {
    enabled();
    const hash = keyHash(ctx.body);
    const deviceId = typeof ctx.body?.deviceId === 'string' ? ctx.body.deviceId : '';
    const dev = deviceId && db.one(
      'SELECT d.id, d.account_id, d.key_hash, d.revoked_at FROM devices d JOIN accounts a ON a.id = d.account_id WHERE d.id = ?', deviceId,
    );
    if (!dev || dev.revoked_at || !dev.key_hash || !timingSafeEqualStr(dev.key_hash, hash)) {
      throw unauthorized('This phone is no longer signed in to EPISTO');
    }
    return db.tx(() => {
      const session = createSession(db, { accountId: dev.account_id, deviceId: dev.id, ttlMs: config.sessionTtlMs, now: ctx.now });
      securityEvent(db, dev.account_id, 'login', { deviceId: dev.id, method: 'device_key' }, ctx.now);
      return { token: session.token, expiresAt: session.expiresAt, deviceId: dev.id, account: accountSummary(db, dev.account_id) };
    });
  }, { auth: false, rate: AUTH_RATE });

  // Sets (or replaces) the key of the device this session belongs to. With a
  // recovery session this is the last step of recovery, as adding a passkey is.
  router.put('/v1/auth/device/key', (ctx) => {
    enabled();
    const hash = keyHash(ctx.body);
    return db.tx(() => {
      const owner = db.one('SELECT id FROM devices WHERE key_hash = ?', hash);
      if (owner && owner.id !== ctx.auth.deviceId) throw conflict('device_key_exists', 'Make a new device key');
      db.run('UPDATE devices SET key_hash = ? WHERE id = ?', hash, ctx.auth.deviceId);
      securityEvent(db, ctx.auth.accountId, 'device_key_set', { deviceId: ctx.auth.deviceId }, ctx.now);
      const out = { ok: true };
      if (ctx.auth.scope === 'recovery') {
        db.run("UPDATE sessions SET scope = 'full', expires_at = ? WHERE id = ?", ctx.now + config.sessionTtlMs, ctx.auth.sessionId);
        out.sessionUpgraded = true;
        out.recoveryCodes = issueRecoveryCodes(db, ctx.auth.accountId, ctx.now);
      }
      return out;
    });
  }, { auth: 'any', rate: AUTH_RATE });
}
