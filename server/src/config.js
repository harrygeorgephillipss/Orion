// Runtime configuration, read from environment variables.
// Secrets (LiveKit secret, etc.) come only from the environment — never from source control.

function list(v, fallback = []) {
  if (!v) return fallback;
  return v.split(',').map((s) => s.trim()).filter(Boolean);
}

export function loadConfig(env = process.env, overrides = {}) {
  const rpId = env.EPISTO_RP_ID || 'localhost';
  const publicUrl = env.EPISTO_PUBLIC_URL || `http://${rpId}:${env.PORT || 8080}`;
  const config = {
    env: env.NODE_ENV || 'development',
    host: env.HOST || '0.0.0.0',
    port: Number(env.PORT || 8080),
    publicUrl,
    dbPath: env.EPISTO_DB_PATH || './data/episto.db',
    mediaDir: env.EPISTO_MEDIA_DIR || './data/media',
    trustProxy: env.EPISTO_TRUST_PROXY === 'true',
    logLevel: env.EPISTO_LOG_LEVEL || 'info',

    // WebAuthn / passkeys
    rpId,
    rpName: env.EPISTO_RP_NAME || 'EPISTO',
    // Exact origins accepted in clientDataJSON. Android apps use
    // "android:apk-key-hash:<base64url SHA-256 of the signing certificate>".
    origins: list(env.EPISTO_ORIGINS, [publicUrl]),
    // For /.well-known/assetlinks.json (Digital Asset Links)
    androidPackage: env.EPISTO_ANDROID_PACKAGE || '',
    androidCertFingerprints: list(env.EPISTO_ANDROID_CERT_SHA256),

    sessionTtlMs: Number(env.EPISTO_SESSION_TTL_DAYS || 90) * 86_400_000,
    challengeTtlMs: 5 * 60_000,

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
