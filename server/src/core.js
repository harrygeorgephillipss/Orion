// The platform-neutral server: every route, the request pipeline (routing,
// rate limits, authentication, JSON bodies, errors) and the realtime hooks.
// Two thin adapters run it: app.js on Node (node:http, node:sqlite, files on
// disk) and worker.js on Cloudflare (a Worker and one SQLite Durable Object).
import { Router } from './http/router.js';
import { RateLimiter } from './lib/ratelimit.js';
import { ApiError, unauthorized, forbidden } from './lib/errors.js';
import { authenticateToken } from './auth/sessions.js';
import { registerAuthRoutes } from './auth/routes.js';
import { registerDeviceKeyRoutes } from './auth/device-keys.js';
import { registerProfileRoutes } from './features/profiles.js';
import { registerConnectionRoutes } from './features/connections.js';
import { registerDiscoverRoutes } from './features/discover.js';
import { registerKeyRoutes } from './features/keys.js';
import { registerConversationRoutes, handleRealtimeMessage } from './features/conversations.js';
import { registerMediaRoutes } from './features/media.js';
import { registerStoryRoutes } from './features/stories.js';
import { registerNoteRoutes } from './features/notes.js';
import { registerCircleRoutes } from './features/circles.js';
import { registerCallRoutes } from './features/calls.js';
import { registerAccountRoutes } from './features/account.js';
import { registerInviteRoutes } from './features/invites.js';
import { registerWebRoutes } from './features/web.js';
import { runRetention } from './jobs/retention.js';
import { VERSION } from './version.js';

export const MAX_JSON_BYTES = 256 * 1024;

export const SECURITY_HEADERS = {
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'X-Frame-Options': 'DENY',
  'Cross-Origin-Resource-Policy': 'same-site',
  'Content-Security-Policy': "default-src 'none'; frame-ancestors 'none'",
  'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
};

/** Parses a JSON request body that must be an object (shared by both adapters). */
export function parseJsonObject(type, text) {
  if (text.length === 0) return {};
  if (!String(type || '').startsWith('application/json')) throw new ApiError(415, 'unsupported_media_type', 'Use application/json');
  try {
    const parsed = JSON.parse(text);
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) throw new Error();
    return parsed;
  } catch {
    throw new ApiError(400, 'invalid_json', 'Body must be a JSON object');
  }
}

export const payloadTooLarge = () => new ApiError(413, 'payload_too_large', 'Request body too large');

/**
 * @param {object} config from loadConfig()
 * @param {{db: object, hub: object, media: object, now: () => number, logger: object}} parts
 *   db: one/all/run/tx over SQLite; hub: realtime fan-out; media: blob storage.
 */
export function createCore(config, { db, hub, media, now, logger }) {
  const limiter = new RateLimiter({ now, scale: config.rateLimitScale });
  const router = new Router();
  const deps = { db, config, hub, media, limiter, logger, now };

  registerAuthRoutes(router, deps);
  registerDeviceKeyRoutes(router, deps);
  registerProfileRoutes(router, deps);
  registerConnectionRoutes(router, deps);
  registerDiscoverRoutes(router, deps);
  registerKeyRoutes(router, deps);
  registerConversationRoutes(router, deps);
  registerMediaRoutes(router, deps);
  registerStoryRoutes(router, deps);
  registerNoteRoutes(router, deps);
  registerCircleRoutes(router, deps);
  registerCallRoutes(router, deps);
  registerAccountRoutes(router, deps);
  registerInviteRoutes(router, deps);
  registerWebRoutes(router, deps);

  router.get('/healthz', () => ({ ok: true, time: now(), version: VERSION, build: config.build || null }), { auth: false });
  router.get('/.well-known/assetlinks.json', () => {
    if (!config.androidPackage || config.androidCertFingerprints.length === 0) return { status: 200, body: [] };
    return {
      status: 200,
      body: [{
        relation: ['delegate_permission/common.handle_all_urls', 'delegate_permission/common.get_login_creds'],
        target: { namespace: 'android_app', package_name: config.androidPackage, sha256_cert_fingerprints: config.androidCertFingerprints },
      }],
    };
  }, { auth: false });

  const errorResult = (err, route) => {
    if (err instanceof ApiError) {
      const headers = err.status === 429 && err.details?.retryAfterSec ? { 'Retry-After': String(err.details.retryAfterSec) } : {};
      return { type: 'json', status: err.status, body: { error: { code: err.code, message: err.message, ...(err.details ? { details: err.details } : {}) } }, headers };
    }
    logger.error('unhandled_error', { route, err: err?.message, stack: err?.stack?.split('\n').slice(0, 4).join(' | ') });
    return { type: 'json', status: 500, body: { error: { code: 'internal', message: 'Something went wrong' } }, headers: {} };
  };

  /**
   * Runs one HTTP request. `req` describes it without tying the core to a platform:
   *   method, pathname, query (URLSearchParams), header(name) (lower-case name),
   *   ip, readJson() → Promise<object>, discard() (drop an unread body),
   *   platform: fields added to the handler's ctx (Node: req, res; Worker: request).
   * Returns { route, result } where result is one of
   *   { type: 'json', status, body, headers } · { type: 'html', status, html, headers }
   *   { type: 'streamed' } (Node wrote the response) · { type: 'response', response } (Worker)
   */
  async function handle(req) {
    let route = 'unmatched';
    try {
      const match = router.match(req.method, req.pathname);
      if (!match.route) {
        req.discard?.();
        throw new ApiError(match.pathMatched ? 405 : 404, match.pathMatched ? 'method_not_allowed' : 'not_found', match.pathMatched ? 'Method not allowed' : 'Not found');
      }
      const r = match.route;
      route = `${r.method} ${r.pattern}`;
      const t = now();
      limiter.hit(`ip:${req.ip}`, 600, 60_000);

      let auth = null;
      const header = String(req.header('authorization') || '');
      if (header.startsWith('Bearer ')) auth = authenticateToken(db, header.slice(7).trim(), t);
      if (r.opts.auth) {
        if (!auth) throw unauthorized();
        if (r.opts.auth === 'full' && auth.scope !== 'full') throw forbidden('Finish account recovery first', 'recovery_incomplete');
      }
      const rate = r.opts.rate;
      if (rate) {
        const who = rate.by === 'account' && auth ? auth.accountId : req.ip;
        limiter.hit(`${rate.key}:${who}`, rate.limit, rate.windowMs);
      }

      const body = r.opts.raw ? null : await req.readJson();
      const ctx = {
        ...req.platform, params: match.params, query: req.query, header: req.header, body, auth, ip: req.ip, now: t, limiter, config,
      };
      const result = await r.handler(ctx);
      if (result && result.__streamed) return { route, result: { type: 'streamed' } };
      if (result && result.__response) return { route, result: { type: 'response', response: result.__response } };
      if (result && typeof result === 'object' && 'status' in result && 'html' in result) {
        return { route, result: { type: 'html', status: result.status, html: result.html, headers: result.headers || {} } };
      }
      if (result && typeof result === 'object' && 'status' in result && 'body' in result) {
        return { route, result: { type: 'json', status: result.status, body: result.body, headers: {} } };
      }
      return { route, result: { type: 'json', status: 200, body: result ?? { ok: true }, headers: {} } };
    } catch (err) {
      return { route, result: errorResult(err, route) };
    }
  }

  return {
    router,
    deps,
    limiter,
    handle,
    /** A full session for the realtime socket, or null. */
    authenticate(token) {
      const id = authenticateToken(db, token, now());
      return id && id.scope === 'full' ? id : null;
    },
    onClientMessage(identity, msg) {
      return handleRealtimeMessage(deps, identity, msg);
    },
    retention() {
      return runRetention(deps);
    },
  };
}
