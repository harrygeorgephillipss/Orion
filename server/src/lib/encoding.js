// Small, dependency-free encoding helpers.

export function b64url(buf) {
  return Buffer.from(buf).toString('base64url');
}

/** Strict-ish base64url decode: rejects characters outside the alphabet. */
export function fromB64url(str, field = 'value') {
  if (typeof str !== 'string' || !/^[A-Za-z0-9_-]*={0,2}$/.test(str)) {
    const err = new Error(`${field} is not base64url`);
    err.code = 'bad_encoding';
    throw err;
  }
  return Buffer.from(str.replace(/=+$/, ''), 'base64url');
}

/** Accepts standard base64 (used for opaque ciphertext payloads). */
export function isBase64(str) {
  return typeof str === 'string' && /^[A-Za-z0-9+/]*={0,2}$/.test(str) && str.length % 4 === 0;
}
