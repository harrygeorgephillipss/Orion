// E2EE key directory for MLS (RFC 9420). The server stores public material
// only: each device's signature public key and its KeyPackages. It never
// sees private keys, group secrets or plaintext.
import { isBase64 } from '../lib/encoding.js';
import { badRequest, conflict, notFound } from '../lib/errors.js';
import { idList } from '../lib/validate.js';
import { securityEvent } from '../auth/sessions.js';
import { isBlockedEither } from './graph.js';

const MAX_UNCLAIMED = 100;
const MAX_KEY_PACKAGE_BYTES = 16 * 1024;

function checkPackage(p, field) {
  if (!p || typeof p.ref !== 'string' || p.ref.length < 8 || p.ref.length > 128 || !/^[A-Za-z0-9+/=_-]+$/.test(p.ref)) {
    throw badRequest('invalid_field', `${field}.ref is invalid`, { field });
  }
  if (!isBase64(p.data) || p.data.length > (MAX_KEY_PACKAGE_BYTES * 4) / 3 + 4) {
    throw badRequest('invalid_field', `${field}.data must be base64 (max 16 KB)`, { field });
  }
}

/** Atomically claims one KeyPackage per active device of `accountId`. */
export function claimForAccount(db, accountId, now) {
  const devices = db.all(
    'SELECT id, identity_key FROM devices WHERE account_id = ? AND revoked_at IS NULL AND identity_key IS NOT NULL ORDER BY created_at',
    accountId,
  );
  return devices.map((d) => {
    let kp = db.one(
      'SELECT id, ref, data FROM key_packages WHERE device_id = ? AND last_resort = 0 AND claimed_at IS NULL ORDER BY id LIMIT 1',
      d.id,
    );
    if (kp) {
      db.run('UPDATE key_packages SET claimed_at = ? WHERE id = ?', now, kp.id);
    } else {
      kp = db.one('SELECT id, ref, data FROM key_packages WHERE device_id = ? AND last_resort = 1 ORDER BY id DESC LIMIT 1', d.id);
    }
    return { accountId, deviceId: d.id, identityKey: d.identity_key, keyPackage: kp ? { ref: kp.ref, data: kp.data } : null };
  });
}

export function registerKeyRoutes(router, { db, hub }) {
  router.put('/v1/devices/current/identity', (ctx) => {
    const key = ctx.body?.signatureKey;
    if (!isBase64(key) || key.length < 40 || key.length > 512) throw badRequest('invalid_field', 'signatureKey must be base64', { field: 'signatureKey' });
    const dev = db.one('SELECT identity_key FROM devices WHERE id = ?', ctx.auth.deviceId);
    if (dev.identity_key === key) return { changed: false };
    db.tx(() => {
      db.run('UPDATE devices SET identity_key = ?, identity_key_set_at = ? WHERE id = ?', key, ctx.now, ctx.auth.deviceId);
      // A new identity key invalidates previously published KeyPackages.
      db.run('DELETE FROM key_packages WHERE device_id = ?', ctx.auth.deviceId);
      if (dev.identity_key) securityEvent(db, ctx.auth.accountId, 'identity_key_changed', { deviceId: ctx.auth.deviceId }, ctx.now);
    });
    if (dev.identity_key) {
      // Tell everyone who shares a conversation so clients can show a key-change notice.
      const peers = db.all(
        `SELECT DISTINCT m2.account_id FROM conversation_members m1
           JOIN conversation_members m2 ON m1.conversation_id = m2.conversation_id
          WHERE m1.account_id = ? AND m1.state = 'active' AND m2.state IN ('active','request')`,
        ctx.auth.accountId,
      ).map((r) => r.account_id);
      hub.emit(peers, 'device.identity_changed', { accountId: ctx.auth.accountId, deviceId: ctx.auth.deviceId });
    }
    return { changed: true };
  });

  router.post('/v1/devices/current/key-packages', (ctx) => {
    const list = ctx.body?.keyPackages ?? [];
    if (!Array.isArray(list) || list.length > MAX_UNCLAIMED) throw badRequest('invalid_field', `keyPackages must be a list of up to ${MAX_UNCLAIMED}`);
    list.forEach((p, i) => checkPackage(p, `keyPackages[${i}]`));
    if (ctx.body?.lastResort) checkPackage(ctx.body.lastResort, 'lastResort');
    const dev = db.one('SELECT identity_key FROM devices WHERE id = ?', ctx.auth.deviceId);
    if (!dev.identity_key) throw conflict('identity_missing', 'Publish this device\'s identity key first');
    return db.tx(() => {
      const unclaimed = db.one('SELECT COUNT(*) AS n FROM key_packages WHERE device_id = ? AND last_resort = 0 AND claimed_at IS NULL', ctx.auth.deviceId).n;
      if (unclaimed + list.length > MAX_UNCLAIMED) throw conflict('too_many_key_packages', `At most ${MAX_UNCLAIMED} unclaimed KeyPackages per device`);
      for (const p of list) {
        db.run('INSERT OR IGNORE INTO key_packages (device_id, ref, data, created_at) VALUES (?, ?, ?, ?)', ctx.auth.deviceId, p.ref, p.data, ctx.now);
      }
      if (ctx.body?.lastResort) {
        db.run('DELETE FROM key_packages WHERE device_id = ? AND last_resort = 1', ctx.auth.deviceId);
        db.run('INSERT INTO key_packages (device_id, ref, data, last_resort, created_at) VALUES (?, ?, ?, 1, ?)', ctx.auth.deviceId, ctx.body.lastResort.ref, ctx.body.lastResort.data, ctx.now);
      }
      const available = db.one('SELECT COUNT(*) AS n FROM key_packages WHERE device_id = ? AND last_resort = 0 AND claimed_at IS NULL', ctx.auth.deviceId).n;
      return { available };
    });
  });

  router.get('/v1/devices/current/key-packages/count', (ctx) => {
    const r = db.one(
      'SELECT SUM(last_resort = 0 AND claimed_at IS NULL) AS available, SUM(last_resort = 1) AS lastResort FROM key_packages WHERE device_id = ?',
      ctx.auth.deviceId,
    );
    return { available: r.available ?? 0, hasLastResort: (r.lastResort ?? 0) > 0 };
  });

  router.post('/v1/key-packages/claim', (ctx) => {
    const ids = idList(ctx.body, 'accountIds', { max: 50 });
    const out = db.tx(() =>
      ids.flatMap((id) => {
        if (id !== ctx.auth.accountId && isBlockedEither(db, ctx.auth.accountId, id)) return [];
        return claimForAccount(db, id, ctx.now).filter((d) => d.deviceId !== ctx.auth.deviceId);
      }),
    );
    return { devices: out };
  }, { rate: { key: 'kp-claim', limit: 60, windowMs: 60_000, by: 'account' } });

  router.get('/v1/accounts/:id/devices', (ctx) => {
    if (ctx.params.id !== ctx.auth.accountId && isBlockedEither(db, ctx.auth.accountId, ctx.params.id)) throw notFound();
    const rows = db.all(
      'SELECT id, identity_key, identity_key_set_at FROM devices WHERE account_id = ? AND revoked_at IS NULL AND identity_key IS NOT NULL',
      ctx.params.id,
    );
    return { devices: rows.map((d) => ({ deviceId: d.id, identityKey: d.identity_key, identityKeySetAt: d.identity_key_set_at })) };
  });

  // ── Per-device inbox (MLS Welcome messages) ───────────────────────────
  router.get('/v1/devices/current/inbox', (ctx) => {
    const rows = db.all('SELECT id, kind, conversation_id, sender_id, payload, created_at FROM device_inbox WHERE device_id = ? ORDER BY id LIMIT 200', ctx.auth.deviceId);
    return {
      items: rows.map((r) => ({ id: r.id, kind: r.kind, conversationId: r.conversation_id, senderId: r.sender_id, payload: r.payload, createdAt: r.created_at })),
    };
  });

  router.post('/v1/devices/current/inbox/ack', (ctx) => {
    const ids = ctx.body?.ids;
    if (!Array.isArray(ids) || ids.length > 500 || !ids.every(Number.isInteger)) throw badRequest('invalid_field', 'ids must be a list of integers');
    db.tx(() => {
      for (const id of ids) db.run('DELETE FROM device_inbox WHERE id = ? AND device_id = ?', id, ctx.auth.deviceId);
    });
    return { ok: true };
  });
}
