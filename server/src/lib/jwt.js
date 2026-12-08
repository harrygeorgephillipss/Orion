// HS256 JWT signing, used to mint LiveKit access tokens.
import crypto from 'node:crypto';

const enc = (obj) => Buffer.from(JSON.stringify(obj)).toString('base64url');

export function signJwtHS256(payload, secret) {
  const header = enc({ alg: 'HS256', typ: 'JWT' });
  const body = enc(payload);
  const sig = crypto.createHmac('sha256', secret).update(`${header}.${body}`).digest('base64url');
  return `${header}.${body}.${sig}`;
}

export function verifyJwtHS256(token, secret) {
  const [h, b, s] = String(token).split('.');
  if (!h || !b || !s) return null;
  const expected = crypto.createHmac('sha256', secret).update(`${h}.${b}`).digest();
  const actual = Buffer.from(s, 'base64url');
  if (expected.length !== actual.length || !crypto.timingSafeEqual(expected, actual)) return null;
  const header = JSON.parse(Buffer.from(h, 'base64url'));
  if (header.alg !== 'HS256') return null;
  return JSON.parse(Buffer.from(b, 'base64url'));
}
