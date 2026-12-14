// Runtime configuration, read from environment variables.
// Secrets (LiveKit secret, etc.) come only from the environment — never from source control.

function list(v, fallback = []) {
  if (!v) return fallback;
  return v.split(',').map((s) => s.trim()).filter(Boolean);
}

/** "ab:cd:…" or "abcd…" → "AB:CD:…" (the form Digital Asset Links expects). */
export function normalizeFingerprint(fp) {
  const hex = String(fp).replace(/[:\s]/g, '').toUpperCase();
  if (!/^[0-9A-F]{64}$/.test(hex)) throw new Error(`EPISTO_ANDROID_CERT_SHA256: not a SHA-256 fingerprint: ${fp}`);
  return hex.match(/../g).join(':');
}

/** The WebAuthn origin Android reports for apps signed with this certificate. */
export function apkKeyHashOrigin(fp) {
  return 'android:apk-key-hash:' + Buffer.from(normalizeFingerprint(fp).replace(/:/g, ''), 'hex').toString('base64url');
}

export function loadConfig(env = process.env, overrides = {}) {
  // On Render, the service's own address is used unless you set these.
  const rpId = env.EPISTO_RP_ID || env.RENDER_EXTERNAL_HOSTNAME || 'localhost';
  const publicUrl = env.EPISTO_PUBLIC_URL || env.RENDER_EXTERNAL_URL || `http://${rpId}:${env.PORT || 8080}`;
  const fingerprints = list(env.EPISTO_ANDROID_CERT_SHA256).map(normalizeFingerprint);
  // Origins accepted in clientDataJSON: the web origin plus, for each signing
  // certificate, the "android:apk-key-hash:…" origin Android apps report.
  const origins = [...new Set([...list(env.EPISTO_ORIGINS, [publicUrl]), ...fingerprints.map(apkKeyHashOrigin)])];
  const config = {
    env: env.NODE_ENV || 'development',
    host: env.HOST || '0.0.0.0',
    port: Number(env.PORT || 8080),
    publicUrl,
    dbPath: env.EPISTO_DB_PATH || './data/episto.db',
    mediaDir: env.EPISTO_MEDIA_DIR || './data/media',
    // Behind a proxy, the client address comes from a header. Prefer a header
    // the proxy sets itself (Render: true-client-ip); otherwise the last
    // X-Forwarded-For entry, which the proxy appended, is used.
    trustProxy: env.EPISTO_TRUST_PROXY === 'true',
    clientIpHeader: (env.EPISTO_CLIENT_IP_HEADER || '').toLowerCase(),
    logLevel: env.EPISTO_LOG_LEVEL || 'info',

    // WebAuthn / passkeys
    rpId,
    rpName: env.EPISTO_RP_NAME || 'EPISTO',
    origins,
    // For /.well-known/assetlinks.json (Digital Asset Links)
    androidPackage: env.EPISTO_ANDROID_PACKAGE || (fingerprints.length ? 'app.episto' : ''),
    androidCertFingerprints: fingerprints,

    sessionTtlMs: Number(env.EPISTO_SESSION_TTL_DAYS || 90) * 86_400_000,
    challengeTtlMs: 5 * 60_000,

    // Sign-up and sign-in with a device key when a phone can't use a passkey
    // (auth/device-keys.js). On unless set to "false".
    allowDeviceKeys: env.EPISTO_ALLOW_DEVICE_KEYS !== 'false',

    // Largest upload the platform can take (Cloudflare: request size and
    // Durable Object memory). Unset on Node: the per-purpose limits apply.
    maxUploadBytes: Number(env.EPISTO_MAX_UPLOAD_MB || 0) * 1024 * 1024 || 0,

    // Shown by /healthz so a deployment can be matched to a commit.
    build: env.EPISTO_BUILD || '',

    // Development-only: lets clients send "dev-plain-v0" envelopes before the
    // MLS client is integrated. Must stay false in production.
    allowDevPlaintext: env.EPISTO_ALLOW_DEV_PLAINTEXT === 'true',

    livekit: {
      url: env.LIVEKIT_URL || '',
      apiKey: env.LIVEKIT_API_KEY || '',
      apiSecret: env.LIVEKIT_API_SECRET || '',
    },

    // Multiplies every rate limit (tests use a large value; production keeps 1).
    rateLimitScale: Number(env.EPISTO_RATE_LIMIT_SCALE || 1),
    retentionIntervalMs: Number(env.EPISTO_RETENTION_INTERVAL_MS || 60_000),
    ...overrides,
  };
  if (config.env === 'production' && config.allowDevPlaintext) {
    throw new Error('EPISTO_ALLOW_DEV_PLAINTEXT must not be enabled in production');
  }
  return config;
}
