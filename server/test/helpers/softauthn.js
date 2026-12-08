// A software WebAuthn authenticator for tests. It builds real CBOR
// attestation objects and ECDSA P-256 signatures, exactly as a platform
// passkey provider would, so the server's verifier is exercised end to end.
import crypto from 'node:crypto';

// ── Minimal CBOR encoder ─────────────────────────────────────────────────
function head(major, n) {
  if (n < 24) return Buffer.from([(major << 5) | n]);
  if (n < 256) return Buffer.from([(major << 5) | 24, n]);
  if (n < 65536) { const b = Buffer.alloc(3); b[0] = (major << 5) | 25; b.writeUInt16BE(n, 1); return b; }
  const b = Buffer.alloc(5); b[0] = (major << 5) | 26; b.writeUInt32BE(n, 1); return b;
}
export function cbor(v) {
  if (typeof v === 'number') return v >= 0 ? head(0, v) : head(1, -1 - v);
  if (Buffer.isBuffer(v)) return Buffer.concat([head(2, v.length), v]);
  if (typeof v === 'string') { const b = Buffer.from(v); return Buffer.concat([head(3, b.length), b]); }
  if (Array.isArray(v)) return Buffer.concat([head(4, v.length), ...v.map(cbor)]);
  if (v instanceof Map) return Buffer.concat([head(5, v.size), ...[...v].flatMap(([k, x]) => [cbor(k), cbor(x)])]);
  if (v === true) return Buffer.from([0xf5]);
  if (v === false) return Buffer.from([0xf4]);
  if (v === null) return Buffer.from([0xf6]);
  throw new Error('cannot encode');
}

const b64u = (b) => Buffer.from(b).toString('base64url');
const sha = (b) => crypto.createHash('sha256').update(b).digest();

export class SoftAuthenticator {
  constructor({ rpId = 'localhost', origin = 'http://localhost', flags = {}, synced = true } = {}) {
    this.rpId = rpId;
    this.origin = origin;
    this.flags = { up: true, uv: true, ...flags };
    this.synced = synced; // synced passkeys report signCount 0
    this.credentials = []; // { id, keyPair, userHandle, signCount }
  }

  flagByte({ at = false } = {}) {
    let f = 0;
    if (this.flags.up) f |= 0x01;
    if (this.flags.uv) f |= 0x04;
    if (this.synced) f |= 0x08 | 0x10;
    if (at) f |= 0x40;
    return f;
  }

  clientData(type, challenge, overrides = {}) {
    return Buffer.from(JSON.stringify({ type, challenge, origin: this.origin, crossOrigin: false, ...overrides }));
  }

  /** Mimics navigator.credentials.create() / CredentialManager.createCredential(). */
  register(publicKey, { clientDataOverrides = {}, rpIdOverride = null, fmt = 'none' } = {}) {
    const keyPair = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
    const jwk = keyPair.publicKey.export({ format: 'jwk' });
    const credId = crypto.randomBytes(32);
    const cose = new Map([[1, 2], [3, -7], [-1, 1], [-2, Buffer.from(jwk.x, 'base64url')], [-3, Buffer.from(jwk.y, 'base64url')]]);
    const counter = Buffer.alloc(4);
    const authData = Buffer.concat([
      sha(rpIdOverride ?? this.rpId),
      Buffer.from([this.flagByte({ at: true })]),
      counter,
      Buffer.alloc(16),
      Buffer.from([0, credId.length]),
      credId,
      cbor(cose),
    ]);
    const attestationObject = cbor(new Map([['fmt', fmt], ['attStmt', new Map()], ['authData', authData]]));
    const clientDataJSON = this.clientData('webauthn.create', publicKey.challenge, clientDataOverrides);
    const cred = { id: b64u(credId), keyPair, userHandle: publicKey.user.id, signCount: 0 };
    this.credentials.push(cred);
    return {
      id: cred.id,
      rawId: cred.id,
      type: 'public-key',
      response: { clientDataJSON: b64u(clientDataJSON), attestationObject: b64u(attestationObject), transports: ['internal', 'hybrid'] },
      clientExtensionResults: {},
    };
  }

  /** Mimics navigator.credentials.get() with discoverable credentials. */
  authenticate(publicKey, { credential = this.credentials[this.credentials.length - 1], clientDataOverrides = {}, signCount = null, tamper = false, userHandle = null } = {}) {
    if (!this.synced) credential.signCount += 1;
    const counter = Buffer.alloc(4);
    counter.writeUInt32BE(signCount ?? (this.synced ? 0 : credential.signCount));
    const authData = Buffer.concat([sha(this.rpId), Buffer.from([this.flagByte()]), counter]);
    const clientDataJSON = this.clientData('webauthn.get', publicKey.challenge, clientDataOverrides);
    let signature = crypto.sign('sha256', Buffer.concat([authData, sha(clientDataJSON)]), { key: credential.keyPair.privateKey, dsaEncoding: 'der' });
    if (tamper) signature = Buffer.concat([signature.subarray(0, signature.length - 1), Buffer.from([signature[signature.length - 1] ^ 1])]);
    return {
      id: credential.id,
      rawId: credential.id,
      type: 'public-key',
      response: {
        clientDataJSON: b64u(clientDataJSON),
        authenticatorData: b64u(authData),
        signature: b64u(signature),
        userHandle: userHandle ?? credential.userHandle,
      },
      clientExtensionResults: {},
    };
  }
}
