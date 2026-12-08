// Token, identifier and secret-hashing helpers built on node:crypto (OpenSSL).
import crypto from 'node:crypto';

export function randomId(bytes = 16) {
  return crypto.randomBytes(bytes).toString('base64url');
}

export function sha256(data) {
  return crypto.createHash('sha256').update(data).digest();
}

export function sha256b64url(data) {
  return sha256(data).toString('base64url');
}

/** Opaque bearer token; only its SHA-256 is stored server-side. */
export function newToken() {
  const token = crypto.randomBytes(32).toString('base64url');
  return { token, hash: sha256b64url(token) };
}

export function timingSafeEqualStr(a, b) {
  const ab = Buffer.from(String(a));
  const bb = Buffer.from(String(b));
  if (ab.length !== bb.length) return false;
  return crypto.timingSafeEqual(ab, bb);
}

// Crockford base32 without I, L, O, U to avoid confusion when read aloud.
const CROCKFORD = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

/** Permanent public identifier, e.g. EPI-82K9-X7P4 (40 random bits). */
export function newEpistoId() {
  const bytes = crypto.randomBytes(5);
  let bits = 0n;
  for (const b of bytes) bits = (bits << 8n) | BigInt(b);
  let out = '';
  for (let i = 0; i < 8; i++) {
    out = CROCKFORD[Number(bits & 31n)] + out;
    bits >>= 5n;
  }
  return `EPI-${out.slice(0, 4)}-${out.slice(4)}`;
}

export const EPISTO_ID_RE = /^EPI-[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}$/;

export function normalizeEpistoId(input) {
  if (typeof input !== 'string') return null;
  const m = /^\s*EPI-?([0-9A-Z]{4})-?([0-9A-Z]{4})\s*$/i.exec(input);
  if (!m) return null;
  const body = (m[1] + m[2]).toUpperCase().replace(/O/g, '0').replace(/[IL]/g, '1');
  const s = `EPI-${body.slice(0, 4)}-${body.slice(4)}`;
  return EPISTO_ID_RE.test(s) ? s : null;
}

// Recovery codes: 10 random Crockford base32 characters (50 bits), shown as
// XXXXX-XXXXX. Stored only as scrypt hashes; each works once.
export function newRecoveryCode() {
  const bytes = crypto.randomBytes(10);
  let out = '';
  for (const b of bytes) out += CROCKFORD[b & 31];
  return `${out.slice(0, 5)}-${out.slice(5)}`;
}

export function normalizeRecoveryCode(code) {
  return String(code || '').toUpperCase().replace(/[^0-9A-Z]/g, '').replace(/O/g, '0').replace(/[IL]/g, '1');
}

const SCRYPT = { N: 16384, r: 8, p: 1, maxmem: 64 * 1024 * 1024 };

export function hashSecret(secret) {
  const salt = crypto.randomBytes(16);
  const hash = crypto.scryptSync(secret, salt, 32, SCRYPT);
  return `scrypt$${salt.toString('base64url')}$${hash.toString('base64url')}`;
}

export function verifySecret(secret, stored) {
  const [scheme, saltB64, hashB64] = String(stored).split('$');
  if (scheme !== 'scrypt') return false;
  const expected = Buffer.from(hashB64, 'base64url');
  const actual = crypto.scryptSync(secret, Buffer.from(saltB64, 'base64url'), expected.length, SCRYPT);
  return crypto.timingSafeEqual(expected, actual);
}
