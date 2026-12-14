// Passkey registration and sign-in, recovery codes, sessions and devices.
import {
  creationOptions, requestOptions, verifyRegistration, verifyAuthentication, peekAssertion, WebAuthnError,
} from './webauthn.js';
import { createDevice, createSession, securityEvent } from './sessions.js';
import {
  randomId, newEpistoId, newRecoveryCode, normalizeRecoveryCode, hashSecret, verifySecret,
} from '../lib/security.js';
import { normalizeUsername, usernameProblem, usernameSkeleton } from '../lib/usernames.js';
import { ApiError, badRequest, conflict, forbidden, notFound, unauthorized } from '../lib/errors.js';
import { str } from '../lib/validate.js';

const RECOVERY_CODE_COUNT = 10;
const RECOVERY_SESSION_MS = 15 * 60_000;

export const AUTH_RATE = { key: 'auth', limit: 20, windowMs: 60_000, by: 'ip' };
export const REGISTER_RATE = { key: 'register', limit: 10, windowMs: 3_600_000, by: 'ip' };
const RECOVERY_RATE = { key: 'recovery', limit: 5, windowMs: 3_600_000, by: 'ip' };

export function usernameAvailability(db, input, { forAccountId = null, now }) {
  const username = normalizeUsername(input);
  const problem = usernameProblem(username);
  if (problem) return { username, available: false, reason: problem };
  const skeleton = usernameSkeleton(username);
  const taken = db.one('SELECT id FROM accounts WHERE username_skeleton = ?', skeleton);
  if (taken && taken.id !== forAccountId) return { username, available: false, reason: 'taken' };
  const hold = db.one('SELECT account_id, release_at FROM username_holds WHERE skeleton = ?', skeleton);
  // A hold keeps a released username for its previous owner; holds left by
  // deleted accounts (account_id NULL) block everyone until they expire.
  if (hold && hold.release_at > now && (hold.account_id === null || hold.account_id !== forAccountId)) {
    return { username, available: false, reason: 'held' };
  }
  return { username, available: true, reason: null };
}

export function issueRecoveryCodes(db, accountId, now) {
  db.run('DELETE FROM recovery_codes WHERE account_id = ?', accountId);
  const codes = [];
  for (let i = 0; i < RECOVERY_CODE_COUNT; i++) {
    const code = newRecoveryCode();
    codes.push(code);
    db.run('INSERT INTO recovery_codes (account_id, code_hash, created_at) VALUES (?, ?, ?)', accountId, hashSecret(normalizeRecoveryCode(code)), now);
  }
  return codes;
}

function newChallenge(db, { kind, accountId = null, payload = {}, ttlMs, now }) {
  const challenge = randomId(32);
  db.run(
    'INSERT INTO challenges (challenge, kind, account_id, payload, expires_at) VALUES (?, ?, ?, ?, ?)',
    challenge, kind, accountId, JSON.stringify(payload), now + ttlMs,
  );
  return challenge;
}

/** Looks up and consumes a challenge exactly once, even if verification later fails. */
function consumeChallenge(db, challenge, kind, now) {
  return db.tx(() => {
    const row = db.one('SELECT * FROM challenges WHERE challenge = ?', String(challenge || ''));
    if (!row || row.kind !== kind) throw badRequest('challenge_invalid', 'Unknown challenge');
    if (row.used_at) throw badRequest('challenge_used', 'Challenge already used');
    db.run('UPDATE challenges SET used_at = ? WHERE challenge = ?', now, row.challenge);
    if (row.expires_at <= now) throw badRequest('challenge_expired', 'Challenge expired');
    return { ...row, payload: JSON.parse(row.payload) };
  });
}

function webAuthnError(e) {
  if (e instanceof WebAuthnError) return new ApiError(400, e.code, e.message);
  if (e.code === 'bad_encoding' || e.code === 'bad_cbor') return new ApiError(400, 'bad_credential', e.message);
  return e;
}

function wrapWebAuthn(fn) {
  try {
    return fn();
  } catch (e) {
    throw webAuthnError(e);
  }
}

async function wrapWebAuthnAsync(fn) {
  try {
    return await fn();
  } catch (e) {
    throw webAuthnError(e);
  }
}

function storeCredential(db, accountId, result, name, now) {
  db.run(
    `INSERT INTO credentials (id, account_id, public_key_jwk, alg, sign_count, transports, aaguid, backup_eligible, backup_state, name, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    result.credentialId, accountId, JSON.stringify(result.publicKeyJwk), result.alg, result.signCount,
    JSON.stringify(result.transports), result.aaguid, result.backupEligible, result.backupState, name, now,
  );
}

/** Inserts a new account with its defaults; returns its id. Call inside db.tx. */
export function createAccount(db, { username, displayName, userHandle, now }) {
  const accountId = randomId();
  let epistoId = newEpistoId();
  while (db.one('SELECT 1 FROM accounts WHERE episto_id = ?', epistoId)) epistoId = newEpistoId();
  db.run(
    `INSERT INTO accounts (id, episto_id, username, username_skeleton, display_name, webauthn_user_handle, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?)`,
    accountId, epistoId, username, usernameSkeleton(username), displayName, userHandle, now,
  );
  db.run('INSERT INTO privacy (account_id) VALUES (?)', accountId);
  db.run("INSERT INTO audience_lists (id, owner_id, kind, name, created_at) VALUES (?, ?, 'close_friends', 'Close Friends', ?)", randomId(), accountId, now);
  return accountId;
}

export function accountSummary(db, accountId) {
  const a = db.one('SELECT * FROM accounts WHERE id = ?', accountId);
  if (!a) return null;
  return {
    id: a.id,
    epistoId: a.episto_id,
    username: a.username,
    displayName: a.display_name,
    bio: a.bio,
    links: JSON.parse(a.links_json),
    avatarMediaId: a.avatar_media_id,
    coverMediaId: a.cover_media_id,
    createdAt: a.created_at,
  };
}

export function registerAuthRoutes(router, { db, config, hub }) {
  // Username availability (rate-limited to slow enumeration).
  router.get('/v1/usernames/:username/available', (ctx) => {
    return usernameAvailability(db, ctx.params.username, { forAccountId: ctx.auth?.accountId, now: ctx.now });
  }, { auth: false, rate: { key: 'username', limit: 30, windowMs: 60_000, by: 'ip' } });

  // ── Registration ──────────────────────────────────────────────────────
  router.post('/v1/auth/register/options', (ctx) => {
    const displayName = str(ctx.body, 'displayName', { min: 1, max: 50 });
    const check = usernameAvailability(db, ctx.body?.username, { now: ctx.now });
    if (!check.available) throw conflict('username_unavailable', 'That username is not available', { reason: check.reason });
    const userHandle = randomId(32);
    const challenge = newChallenge(db, {
      kind: 'register', payload: { username: check.username, displayName, userHandle }, ttlMs: config.challengeTtlMs, now: ctx.now,
    });
    return {
      publicKey: creationOptions({
        rpId: config.rpId, rpName: config.rpName, challenge, userHandle, username: check.username, displayName,
      }),
    };
  }, { auth: false, rate: REGISTER_RATE });

  router.post('/v1/auth/register/verify', async (ctx) => {
    const credential = ctx.body?.credential;
    const claimed = wrapWebAuthn(() => peekAssertion(credential)).challenge;
    const ch = consumeChallenge(db, claimed, 'register', ctx.now);
    const result = await wrapWebAuthnAsync(() => verifyRegistration({ credential, challenge: ch.challenge, origins: config.origins, rpId: config.rpId }));
    const { username, displayName, userHandle } = ch.payload;

    return db.tx(() => {
      const check = usernameAvailability(db, username, { now: ctx.now });
      if (!check.available) throw conflict('username_unavailable', 'That username was just taken', { reason: check.reason });
      if (db.one('SELECT 1 FROM credentials WHERE id = ?', result.credentialId)) throw conflict('credential_exists', 'Passkey already registered');

      const accountId = createAccount(db, { username, displayName, userHandle, now: ctx.now });
      storeCredential(db, accountId, result, str(ctx.body, 'passkeyName', { optional: true, max: 40 }) || 'Passkey', ctx.now);
      const deviceId = createDevice(db, { accountId, name: ctx.body?.deviceName, platform: ctx.body?.platform, now: ctx.now });
      const session = createSession(db, { accountId, deviceId, ttlMs: config.sessionTtlMs, now: ctx.now });
      const recoveryCodes = issueRecoveryCodes(db, accountId, ctx.now);
      securityEvent(db, accountId, 'account_created', { deviceId }, ctx.now);
      return {
        status: 201,
        body: { token: session.token, expiresAt: session.expiresAt, deviceId, account: accountSummary(db, accountId), recoveryCodes },
      };
    });
  }, { auth: false, rate: REGISTER_RATE });

  // ── Sign-in (discoverable credentials; no username needed) ────────────
  router.post('/v1/auth/login/options', (ctx) => {
    const challenge = newChallenge(db, { kind: 'login', ttlMs: config.challengeTtlMs, now: ctx.now });
    return { publicKey: requestOptions({ rpId: config.rpId, challenge }) };
  }, { auth: false, rate: AUTH_RATE });

  router.post('/v1/auth/login/verify', async (ctx) => {
    const credential = ctx.body?.credential;
    const peek = wrapWebAuthn(() => peekAssertion(credential));
    const ch = consumeChallenge(db, peek.challenge, 'login', ctx.now);
    const stored = db.one('SELECT * FROM credentials WHERE id = ?', peek.credentialId);
    if (!stored) throw unauthorized('This passkey is not registered with EPISTO');
    const account = db.one('SELECT * FROM accounts WHERE id = ?', stored.account_id);
    let result;
    try {
      result = await wrapWebAuthnAsync(() => verifyAuthentication({
        credential, challenge: ch.challenge, origins: config.origins, rpId: config.rpId, stored, expectedUserHandle: account.webauthn_user_handle,
      }));
    } catch (e) {
      securityEvent(db, account.id, 'login_failed', { reason: e.code }, ctx.now);
      throw e;
    }
    return db.tx(() => {
      // Verification awaited Web Crypto, so check again that nothing changed
      // meanwhile (the passkey removed, or a second sign-in with the same counter).
      const current = db.one('SELECT sign_count FROM credentials WHERE id = ?', stored.id);
      if (!current) throw unauthorized('This passkey is not registered with EPISTO');
      if ((result.signCount !== 0 || current.sign_count !== 0) && result.signCount <= current.sign_count) {
        throw new ApiError(400, 'counter_regression', 'signature counter did not increase');
      }
      db.run('UPDATE credentials SET sign_count = ?, backup_state = ?, last_used_at = ? WHERE id = ?', result.signCount, result.backupState, ctx.now, stored.id);
      let deviceId = typeof ctx.body?.deviceId === 'string' ? ctx.body.deviceId : null;
      if (deviceId && !db.one('SELECT 1 FROM devices WHERE id = ? AND account_id = ? AND revoked_at IS NULL', deviceId, account.id)) deviceId = null;
      if (!deviceId) deviceId = createDevice(db, { accountId: account.id, name: ctx.body?.deviceName, platform: ctx.body?.platform, now: ctx.now });
      const session = createSession(db, { accountId: account.id, deviceId, ttlMs: config.sessionTtlMs, now: ctx.now });
      securityEvent(db, account.id, 'login', { deviceId, credentialId: stored.id }, ctx.now);
      hub.emit([account.id], 'security.new_login', { deviceId, at: ctx.now }, { exceptDeviceId: deviceId });
      return { token: session.token, expiresAt: session.expiresAt, deviceId, account: accountSummary(db, account.id) };
    });
  }, { auth: false, rate: AUTH_RATE });

  // ── Passkey management ────────────────────────────────────────────────
  router.get('/v1/auth/passkeys', (ctx) => {
    return {
      passkeys: db.all('SELECT id, name, created_at, last_used_at, backup_state FROM credentials WHERE account_id = ? ORDER BY created_at', ctx.auth.accountId)
        .map((c) => ({ id: c.id, name: c.name, createdAt: c.created_at, lastUsedAt: c.last_used_at, synced: !!c.backup_state })),
    };
  });

  // Also callable with a recovery-scoped session: this is how recovery ends.
  router.post('/v1/auth/passkeys/options', (ctx) => {
    const a = db.one('SELECT * FROM accounts WHERE id = ?', ctx.auth.accountId);
    const existing = db.all('SELECT id FROM credentials WHERE account_id = ?', a.id).map((r) => r.id);
    const challenge = newChallenge(db, { kind: 'add_passkey', accountId: a.id, ttlMs: config.challengeTtlMs, now: ctx.now });
    return {
      publicKey: creationOptions({
        rpId: config.rpId, rpName: config.rpName, challenge, userHandle: a.webauthn_user_handle,
        username: a.username, displayName: a.display_name, excludeCredentialIds: existing,
      }),
    };
  }, { auth: 'any', rate: AUTH_RATE });

  router.post('/v1/auth/passkeys/verify', async (ctx) => {
    const credential = ctx.body?.credential;
    const claimed = wrapWebAuthn(() => peekAssertion(credential)).challenge;
    const ch = consumeChallenge(db, claimed, 'add_passkey', ctx.now);
    if (ch.account_id !== ctx.auth.accountId) throw forbidden('Challenge belongs to another account');
    const result = await wrapWebAuthnAsync(() => verifyRegistration({ credential, challenge: ch.challenge, origins: config.origins, rpId: config.rpId }));
    return db.tx(() => {
      if (db.one('SELECT 1 FROM credentials WHERE id = ?', result.credentialId)) throw conflict('credential_exists', 'Passkey already registered');
      storeCredential(db, ctx.auth.accountId, result, str(ctx.body, 'name', { optional: true, max: 40 }) || 'Passkey', ctx.now);
      securityEvent(db, ctx.auth.accountId, 'passkey_added', { credentialId: result.credentialId }, ctx.now);
      const out = { passkeyId: result.credentialId };
      if (ctx.auth.scope === 'recovery') {
        // Recovery completes: upgrade this session to a normal one.
        db.run("UPDATE sessions SET scope = 'full', expires_at = ? WHERE id = ?", ctx.now + config.sessionTtlMs, ctx.auth.sessionId);
        out.sessionUpgraded = true;
        out.recoveryCodes = issueRecoveryCodes(db, ctx.auth.accountId, ctx.now);
      }
      hub.emit([ctx.auth.accountId], 'security.passkey_added', { at: ctx.now }, { exceptDeviceId: ctx.auth.deviceId });
      return { status: 201, body: out };
    });
  }, { auth: 'any', rate: AUTH_RATE });

  router.patch('/v1/auth/passkeys/:id', (ctx) => {
    const name = str(ctx.body, 'name', { min: 1, max: 40 });
    const r = db.run('UPDATE credentials SET name = ? WHERE id = ? AND account_id = ?', name, ctx.params.id, ctx.auth.accountId);
    if (!r.changes) throw notFound();
    return { ok: true };
  });

  router.delete('/v1/auth/passkeys/:id', (ctx) => {
    return db.tx(() => {
      const count = db.one('SELECT COUNT(*) AS n FROM credentials WHERE account_id = ?', ctx.auth.accountId).n;
      const row = db.one('SELECT id FROM credentials WHERE id = ? AND account_id = ?', ctx.params.id, ctx.auth.accountId);
      if (!row) throw notFound();
      if (count <= 1) throw conflict('last_passkey', 'Add another passkey before removing your only one');
      db.run('DELETE FROM credentials WHERE id = ?', row.id);
      securityEvent(db, ctx.auth.accountId, 'passkey_removed', { credentialId: row.id }, ctx.now);
      return { ok: true };
    });
  });

  // ── Recovery codes ────────────────────────────────────────────────────
  router.get('/v1/auth/recovery-codes', (ctx) => {
    const r = db.one('SELECT COUNT(*) AS total, SUM(used_at IS NULL) AS remaining FROM recovery_codes WHERE account_id = ?', ctx.auth.accountId);
    return { total: r.total, remaining: r.remaining ?? 0 };
  });

  router.post('/v1/auth/recovery-codes/regenerate', (ctx) => {
    const codes = db.tx(() => issueRecoveryCodes(db, ctx.auth.accountId, ctx.now));
    securityEvent(db, ctx.auth.accountId, 'recovery_codes_regenerated', {}, ctx.now);
    return { recoveryCodes: codes };
  }, { rate: { key: 'regen', limit: 5, windowMs: 3_600_000, by: 'account' } });

  // Recovery sign-in: a valid unused code yields a short, restricted session
  // whose only power is to register a new passkey.
  router.post('/v1/auth/recovery', (ctx) => {
    const username = normalizeUsername(ctx.body?.username);
    const code = normalizeRecoveryCode(ctx.body?.code);
    ctx.limiter.hit(`recovery-user:${username}`, 5, 3_600_000);
    const account = db.one('SELECT id FROM accounts WHERE username = ?', username);
    const invalid = () => unauthorized('That username and recovery code do not match');
    if (!account || code.length !== 10) throw invalid();
    const rows = db.all('SELECT id, code_hash FROM recovery_codes WHERE account_id = ? AND used_at IS NULL', account.id);
    const match = rows.find((r) => verifySecret(code, r.code_hash));
    if (!match) {
      securityEvent(db, account.id, 'recovery_failed', {}, ctx.now);
      throw invalid();
    }
    return db.tx(() => {
      const used = db.run('UPDATE recovery_codes SET used_at = ? WHERE id = ? AND used_at IS NULL', ctx.now, match.id);
      if (!used.changes) throw invalid();
      const deviceId = createDevice(db, { accountId: account.id, name: ctx.body?.deviceName, platform: ctx.body?.platform, now: ctx.now });
      const session = createSession(db, { accountId: account.id, deviceId, scope: 'recovery', ttlMs: RECOVERY_SESSION_MS, now: ctx.now });
      securityEvent(db, account.id, 'recovery_used', { deviceId }, ctx.now);
      hub.emit([account.id], 'security.recovery_used', { deviceId, at: ctx.now });
      return { token: session.token, expiresAt: session.expiresAt, deviceId, scope: 'recovery' };
    });
  }, { auth: false, rate: RECOVERY_RATE });

  // ── Sessions & devices ────────────────────────────────────────────────
  router.post('/v1/auth/logout', (ctx) => {
    db.run('UPDATE sessions SET revoked_at = ? WHERE id = ?', ctx.now, ctx.auth.sessionId);
    hub.disconnect({ accountId: ctx.auth.accountId, sessionId: ctx.auth.sessionId });
    return { ok: true };
  }, { auth: 'any' });

  router.get('/v1/sessions', (ctx) => {
    const rows = db.all(
      `SELECT s.id, s.created_at, s.last_seen_at, s.expires_at, s.scope, d.id AS device_id, d.name, d.platform
         FROM sessions s JOIN devices d ON d.id = s.device_id
        WHERE s.account_id = ? AND s.revoked_at IS NULL AND s.expires_at > ? AND d.revoked_at IS NULL
        ORDER BY s.last_seen_at DESC`,
      ctx.auth.accountId, ctx.now,
    );
    return {
      sessions: rows.map((r) => ({
        id: r.id, deviceId: r.device_id, deviceName: r.name, platform: r.platform, scope: r.scope,
        createdAt: r.created_at, lastSeenAt: r.last_seen_at, expiresAt: r.expires_at, current: r.id === ctx.auth.sessionId,
      })),
    };
  });

  router.delete('/v1/sessions/:id', (ctx) => {
    const r = db.run('UPDATE sessions SET revoked_at = ? WHERE id = ? AND account_id = ? AND revoked_at IS NULL', ctx.now, ctx.params.id, ctx.auth.accountId);
    if (!r.changes) throw notFound();
    securityEvent(db, ctx.auth.accountId, 'session_revoked', { sessionId: ctx.params.id }, ctx.now);
    hub.disconnect({ accountId: ctx.auth.accountId, sessionId: ctx.params.id });
    return { ok: true };
  });

  router.get('/v1/devices', (ctx) => {
    const rows = db.all(
      'SELECT id, name, platform, identity_key, identity_key_set_at, created_at, last_seen_at FROM devices WHERE account_id = ? AND revoked_at IS NULL ORDER BY last_seen_at DESC',
      ctx.auth.accountId,
    );
    return {
      devices: rows.map((d) => ({
        id: d.id, name: d.name, platform: d.platform, hasIdentityKey: !!d.identity_key,
        createdAt: d.created_at, lastSeenAt: d.last_seen_at, current: d.id === ctx.auth.deviceId,
      })),
    };
  });

  router.delete('/v1/devices/:id', (ctx) => {
    return db.tx(() => {
      const dev = db.one('SELECT id FROM devices WHERE id = ? AND account_id = ? AND revoked_at IS NULL', ctx.params.id, ctx.auth.accountId);
      if (!dev) throw notFound();
      db.run('UPDATE devices SET revoked_at = ? WHERE id = ?', ctx.now, dev.id);
      db.run('UPDATE sessions SET revoked_at = ? WHERE device_id = ? AND revoked_at IS NULL', ctx.now, dev.id);
      db.run('DELETE FROM key_packages WHERE device_id = ?', dev.id);
      db.run('DELETE FROM device_inbox WHERE device_id = ?', dev.id);
      securityEvent(db, ctx.auth.accountId, 'device_revoked', { deviceId: dev.id }, ctx.now);
      hub.disconnect({ accountId: ctx.auth.accountId, deviceId: dev.id });
      // Other devices must remove this device's leaf from every MLS group.
      hub.emit([ctx.auth.accountId], 'device.revoked', { deviceId: dev.id });
      return { ok: true };
    });
  });

  router.get('/v1/security/events', (ctx) => {
    return {
      events: db.all('SELECT kind, detail, created_at FROM security_events WHERE account_id = ? ORDER BY id DESC LIMIT 50', ctx.auth.accountId)
        .map((e) => ({ kind: e.kind, detail: JSON.parse(e.detail), at: e.created_at })),
    };
  });
}
