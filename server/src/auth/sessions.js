import { newToken, randomId, sha256b64url } from '../lib/security.js';

export function createDevice(db, { accountId, name, platform, now }) {
  const id = randomId();
  db.run(
    'INSERT INTO devices (id, account_id, name, platform, created_at, last_seen_at) VALUES (?, ?, ?, ?, ?, ?)',
    id, accountId, (name || 'Device').slice(0, 60), (platform || 'unknown').slice(0, 20), now, now,
  );
  return id;
}

export function createSession(db, { accountId, deviceId, scope = 'full', ttlMs, now }) {
  const { token, hash } = newToken();
  const id = randomId();
  const expiresAt = now + ttlMs;
  db.run(
    'INSERT INTO sessions (id, token_hash, account_id, device_id, scope, created_at, last_seen_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    id, hash, accountId, deviceId, scope, now, now, expiresAt,
  );
  return { token, sessionId: id, expiresAt, scope };
}

export function authenticateToken(db, token, now) {
  if (typeof token !== 'string' || token.length < 20 || token.length > 100) return null;
  const row = db.one(
    `SELECT s.id, s.account_id, s.device_id, s.scope, s.expires_at, s.last_seen_at
       FROM sessions s JOIN devices d ON d.id = s.device_id JOIN accounts a ON a.id = s.account_id
      WHERE s.token_hash = ? AND s.revoked_at IS NULL AND d.revoked_at IS NULL`,
    sha256b64url(token),
  );
  if (!row || row.expires_at <= now) return null;
  if (now - row.last_seen_at > 60_000) {
    db.run('UPDATE sessions SET last_seen_at = ? WHERE id = ?', now, row.id);
    db.run('UPDATE devices SET last_seen_at = ? WHERE id = ?', now, row.device_id);
  }
  return { sessionId: row.id, accountId: row.account_id, deviceId: row.device_id, scope: row.scope };
}

export function securityEvent(db, accountId, kind, detail, now) {
  db.run(
    'INSERT INTO security_events (account_id, kind, detail, created_at) VALUES (?, ?, ?, ?)',
    accountId, kind, JSON.stringify(detail || {}), now,
  );
}
