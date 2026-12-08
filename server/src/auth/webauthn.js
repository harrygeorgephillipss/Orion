// Server-side WebAuthn (passkey) ceremony verification, per W3C WebAuthn Level 3
// §7.1 (registration) and §7.2 (authentication).
//
// Cryptographic primitives come from node:crypto (OpenSSL). This module only
// parses and checks the protocol structures. Attestation statements are not
// evaluated: EPISTO requests `attestation: "none"` and makes no trust decision
// based on authenticator make or model (see docs/adr/0004-passkeys.md).
import crypto from 'node:crypto';
import { decodeCbor, decodeCborPrefix } from '../lib/cbor.js';
import { b64url, fromB64url } from '../lib/encoding.js';

export const ALG_ES256 = -7;
export const ALG_EDDSA = -8;
export const ALG_RS256 = -257;
export const SUPPORTED_ALGS = [ALG_ES256, ALG_EDDSA, ALG_RS256];

const FLAG_UP = 0x01;
const FLAG_UV = 0x04;
const FLAG_BE = 0x08;
const FLAG_BS = 0x10;
const FLAG_AT = 0x40;
const FLAG_ED = 0x80;

export class WebAuthnError extends Error {
  constructor(code, message) {
    super(message || code);
    this.code = code;
  }
}
const fail = (code, message) => {
  throw new WebAuthnError(code, message);
};

// ── Options ──────────────────────────────────────────────────────────────

export function creationOptions({ rpId, rpName, challenge, userHandle, username, displayName, excludeCredentialIds = [] }) {
  return {
    challenge,
    rp: { id: rpId, name: rpName },
    user: { id: userHandle, name: username, displayName },
    pubKeyCredParams: SUPPORTED_ALGS.map((alg) => ({ type: 'public-key', alg })),
    timeout: 300000,
    attestation: 'none',
    authenticatorSelection: {
      residentKey: 'required',
      requireResidentKey: true,
      userVerification: 'required',
    },
    excludeCredentials: excludeCredentialIds.map((id) => ({ type: 'public-key', id })),
  };
}

export function requestOptions({ rpId, challenge, allowCredentialIds = [] }) {
  return {
    challenge,
    rpId,
    timeout: 300000,
    userVerification: 'required',
    allowCredentials: allowCredentialIds.map((id) => ({ type: 'public-key', id })),
  };
}

// ── Parsing ──────────────────────────────────────────────────────────────

/** Accepts both the standard nested JSON and a flat variant. */
export function normalizeCredential(c) {
  if (!c || typeof c !== 'object') fail('bad_credential', 'credential missing');
  const r = c.response && typeof c.response === 'object' ? c.response : c;
  const id = c.id ?? c.rawId;
  if (typeof id !== 'string' || id.length === 0 || id.length > 1400) fail('bad_credential', 'credential id missing');
  if (c.type !== undefined && c.type !== 'public-key') fail('bad_credential', 'credential type must be public-key');
  const rawId = c.rawId ?? id;
  if (b64url(fromB64url(rawId, 'rawId')) !== b64url(fromB64url(id, 'id'))) fail('bad_credential', 'id and rawId differ');
  return {
    id: b64url(fromB64url(id, 'id')),
    clientDataJSON: r.clientDataJSON,
    attestationObject: r.attestationObject,
    authenticatorData: r.authenticatorData,
    signature: r.signature,
    userHandle: r.userHandle || null,
    transports: Array.isArray(r.transports) ? r.transports.filter((t) => typeof t === 'string').slice(0, 8) : [],
  };
}

export function parseClientData(clientDataJSONb64) {
  const raw = fromB64url(clientDataJSONb64, 'clientDataJSON');
  if (raw.length > 4096) fail('bad_client_data', 'clientDataJSON too large');
  let data;
  try {
    data = JSON.parse(raw.toString('utf8'));
  } catch {
    fail('bad_client_data', 'clientDataJSON is not JSON');
  }
  if (typeof data.type !== 'string' || typeof data.challenge !== 'string' || typeof data.origin !== 'string') {
    fail('bad_client_data', 'clientDataJSON missing fields');
  }
  return { ...data, raw };
}

export function parseAuthData(buf) {
  if (buf.length < 37) fail('bad_auth_data', 'authenticatorData too short');
  const rpIdHash = buf.subarray(0, 32);
  const flags = buf[32];
  const signCount = buf.readUInt32BE(33);
  let offset = 37;
  const out = {
    rpIdHash,
    flags,
    up: !!(flags & FLAG_UP),
    uv: !!(flags & FLAG_UV),
    be: !!(flags & FLAG_BE),
    bs: !!(flags & FLAG_BS),
    signCount,
  };
  if (flags & FLAG_AT) {
    if (buf.length < offset + 18) fail('bad_auth_data', 'attested credential data truncated');
    out.aaguid = buf.subarray(offset, offset + 16).toString('hex');
    offset += 16;
    const idLen = buf.readUInt16BE(offset);
    offset += 2;
    if (idLen > 1023 || buf.length < offset + idLen) fail('bad_auth_data', 'credential id length invalid');
    out.credentialId = Buffer.from(buf.subarray(offset, offset + idLen));
    offset += idLen;
    const key = decodeCborPrefix(buf, offset);
    out.credentialPublicKey = key.value;
    offset = key.offset;
  }
  if (flags & FLAG_ED) {
    const ext = decodeCborPrefix(buf, offset);
    out.extensions = ext.value;
    offset = ext.offset;
  }
  if (offset !== buf.length) fail('bad_auth_data', 'unexpected trailing bytes in authenticatorData');
  return out;
}

export function coseToJwk(cose) {
  if (!(cose instanceof Map)) fail('bad_public_key', 'COSE key must be a map');
  const kty = cose.get(1);
  const alg = cose.get(3);
  let jwk;
  if (kty === 2) {
    if (alg !== ALG_ES256 || cose.get(-1) !== 1) fail('unsupported_alg', 'only ES256 on P-256 is supported for EC2 keys');
    const x = cose.get(-2);
    const y = cose.get(-3);
    if (!Buffer.isBuffer(x) || !Buffer.isBuffer(y) || x.length !== 32 || y.length !== 32) fail('bad_public_key', 'bad EC2 coordinates');
    jwk = { kty: 'EC', crv: 'P-256', x: b64url(x), y: b64url(y) };
  } else if (kty === 1) {
    if (alg !== ALG_EDDSA || cose.get(-1) !== 6) fail('unsupported_alg', 'only Ed25519 is supported for OKP keys');
    const x = cose.get(-2);
    if (!Buffer.isBuffer(x) || x.length !== 32) fail('bad_public_key', 'bad Ed25519 key');
    jwk = { kty: 'OKP', crv: 'Ed25519', x: b64url(x) };
  } else if (kty === 3) {
    if (alg !== ALG_RS256) fail('unsupported_alg', 'only RS256 is supported for RSA keys');
    const n = cose.get(-1);
    const e = cose.get(-2);
    if (!Buffer.isBuffer(n) || !Buffer.isBuffer(e) || n.length < 256) fail('bad_public_key', 'RSA key must be at least 2048 bits');
    jwk = { kty: 'RSA', n: b64url(n), e: b64url(e) };
  } else {
    fail('unsupported_alg', 'unsupported key type');
  }
  try {
    crypto.createPublicKey({ key: jwk, format: 'jwk' }); // validates the key (e.g. point on curve)
  } catch {
    fail('bad_public_key', 'public key failed validation');
  }
  return { jwk, alg };
}

export function verifySignature(alg, jwk, data, signature) {
  const key = crypto.createPublicKey({ key: jwk, format: 'jwk' });
  try {
    if (alg === ALG_ES256) return crypto.verify('sha256', data, { key, dsaEncoding: 'der' }, signature);
    if (alg === ALG_RS256) return crypto.verify('sha256', data, { key, padding: crypto.constants.RSA_PKCS1_PADDING }, signature);
    if (alg === ALG_EDDSA) return crypto.verify(null, data, key, signature);
  } catch {
    return false;
  }
  return false;
}

function checkClientData(clientData, { type, challenge, origins }) {
  if (clientData.type !== type) fail('wrong_type', `clientData.type must be ${type}`);
  if (clientData.challenge !== challenge) fail('challenge_mismatch', 'challenge does not match');
  if (!origins.includes(clientData.origin)) fail('origin_not_allowed', `origin ${clientData.origin} is not allowed`);
  if (clientData.crossOrigin === true) fail('cross_origin', 'cross-origin ceremonies are not accepted');
}

function checkAuthDataBasics(auth, rpId) {
  const expected = crypto.createHash('sha256').update(rpId).digest();
  if (!crypto.timingSafeEqual(expected, auth.rpIdHash)) fail('rp_id_mismatch', 'rpIdHash does not match');
  if (!auth.up) fail('user_not_present', 'user presence flag not set');
  if (!auth.uv) fail('user_not_verified', 'user verification is required');
  if (!auth.be && auth.bs) fail('bad_flags', 'backup state set without backup eligibility');
}

// ── Ceremonies ───────────────────────────────────────────────────────────

/**
 * Verifies a registration response. The caller has already looked up and
 * consumed the challenge (one-time) and passes it in.
 */
export function verifyRegistration({ credential, challenge, origins, rpId }) {
  const c = normalizeCredential(credential);
  if (typeof c.attestationObject !== 'string') fail('bad_credential', 'attestationObject missing');
  const clientData = parseClientData(c.clientDataJSON);
  checkClientData(clientData, { type: 'webauthn.create', challenge, origins });

  const att = decodeCbor(fromB64url(c.attestationObject, 'attestationObject'));
  if (!(att instanceof Map)) fail('bad_attestation', 'attestationObject must be a map');
  const fmt = att.get('fmt');
  const authDataBuf = att.get('authData');
  const attStmt = att.get('attStmt');
  if (typeof fmt !== 'string' || !Buffer.isBuffer(authDataBuf) || !(attStmt instanceof Map)) {
    fail('bad_attestation', 'attestationObject missing fmt/authData/attStmt');
  }
  if (fmt === 'none' && attStmt.size !== 0) fail('bad_attestation', '"none" attestation must have an empty statement');

  const auth = parseAuthData(authDataBuf);
  checkAuthDataBasics(auth, rpId);
  if (!auth.credentialId || !auth.credentialPublicKey) fail('bad_auth_data', 'attested credential data missing');
  if (b64url(auth.credentialId) !== c.id) fail('bad_credential', 'credential id does not match authenticator data');

  const { jwk, alg } = coseToJwk(auth.credentialPublicKey);
  return {
    credentialId: c.id,
    publicKeyJwk: jwk,
    alg,
    signCount: auth.signCount,
    aaguid: auth.aaguid,
    backupEligible: auth.be,
    backupState: auth.bs,
    transports: c.transports,
    attestationFormat: fmt,
  };
}

/** Parses just enough of an assertion to find which credential and challenge it claims. */
export function peekAssertion(credential) {
  const c = normalizeCredential(credential);
  const clientData = parseClientData(c.clientDataJSON);
  return { credentialId: c.id, challenge: clientData.challenge, userHandle: c.userHandle };
}

/**
 * Verifies an authentication assertion against a stored credential row
 * ({ public_key_jwk, alg, sign_count, ... }).
 */
export function verifyAuthentication({ credential, challenge, origins, rpId, stored, expectedUserHandle }) {
  const c = normalizeCredential(credential);
  if (typeof c.authenticatorData !== 'string' || typeof c.signature !== 'string') fail('bad_credential', 'assertion fields missing');
  const clientData = parseClientData(c.clientDataJSON);
  checkClientData(clientData, { type: 'webauthn.get', challenge, origins });

  const authBuf = fromB64url(c.authenticatorData, 'authenticatorData');
  const auth = parseAuthData(authBuf);
  checkAuthDataBasics(auth, rpId);

  if (c.userHandle && expectedUserHandle && c.userHandle !== expectedUserHandle) fail('user_handle_mismatch', 'userHandle mismatch');

  const signed = Buffer.concat([authBuf, crypto.createHash('sha256').update(clientData.raw).digest()]);
  const sig = fromB64url(c.signature, 'signature');
  if (!verifySignature(stored.alg, JSON.parse(stored.public_key_jwk), signed, sig)) fail('bad_signature', 'signature verification failed');

  // Signature counter: synced passkeys report 0. A non-increasing non-zero
  // counter suggests a cloned authenticator.
  if ((auth.signCount !== 0 || stored.sign_count !== 0) && auth.signCount <= stored.sign_count) {
    fail('counter_regression', 'signature counter did not increase');
  }
  return { signCount: auth.signCount, backupState: auth.bs, backupEligible: auth.be };
}
