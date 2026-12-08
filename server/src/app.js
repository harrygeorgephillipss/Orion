// HTTP + WebSocket application wiring.
import http from 'node:http';
import { Router } from './http/router.js';
import { Database } from './db/database.js';
import { Hub } from './ws/hub.js';
import { RateLimiter } from './lib/ratelimit.js';
import { createLogger } from './lib/logger.js';
import { ApiError, unauthorized, forbidden } from './lib/errors.js';
import { authenticateToken } from './auth/sessions.js';
import { registerAuthRoutes } from './auth/routes.js';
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

const MAX_JSON_BYTES = 256 * 1024;

const SECURITY_HEADERS = {
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'X-Frame-Options': 'DENY',
  'Cross-Origin-Resource-Policy': 'same-site',
  'Content-Security-Policy': "default-src 'none'; frame-ancestors 'none'",
  'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
};

function readJson(req) {
  return new Promise((resolve, reject) => {
    const type = String(req.headers['content-type'] || '');
    if (req.method === 'GET' || req.method === 'DELETE') {
      req.resume();
      return resolve({});
    }
    let size = 0;
    const chunks = [];
    req.on('data', (c) => {
      size += c.length;
      if (size > MAX_JSON_BYTES) {
        reject(new ApiError(413, 'payload_too_large', 'Request body too large'));
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => {
      if (size === 0) return resolve({});
      if (!type.startsWith('application/json')) return reject(new ApiError(415, 'unsupported_media_type', 'Use application/json'));
      try {
        const parsed = JSON.parse(Buffer.concat(chunks).toString('utf8'));
        if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) throw new Error();
        resolve(parsed);
      } catch {
        reject(new ApiError(400, 'invalid_json', 'Body must be a JSON object'));
      }
    });
    req.on('error', reject);
  });
}

export function createApp(config, { now = () => Date.now(), logger = createLogger(config.logLevel) } = {}) {
  const db = new Database(config.dbPath);
  const limiter = new RateLimiter({ now, scale: config.rateLimitScale });
  const router = new Router();

  const hub = new Hub({
    authenticate: (token) => {
      const id = authenticateToken(db, token, now());
      return id && id.scope === 'full' ? id : null;
    },
    onClientMessage: (identity, msg) => handleRealtimeMessage({ db, hub, config, now }, identity, msg),
    logger,
    allowedOrigins: config.origins.filter((o) => o.startsWith('http')),
  });

  const deps = { db, config, hub, limiter, logger, now };
  registerAuthRoutes(router, deps);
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

  router.get('/healthz', () => ({ ok: true, time: now() }), { auth: false });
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

  const clientIp = (req) => {
    if (config.clientIpHeader) {
      const v = String(req.headers[config.clientIpHeader] || '').trim();
      if (v) return v;
    }
    if (config.trustProxy) {
      // Proxies append to X-Forwarded-For; earlier entries come from the client
      // and can be forged, so only the last one is trusted.
      const hops = String(req.headers['x-forwarded-for'] || '').split(',').map((h) => h.trim()).filter(Boolean);
      if (hops.length) return hops[hops.length - 1];
    }
    return req.socket.remoteAddress || 'unknown';
  };

  const send = (res, status, body, extraHeaders = {}) => {
    if (res.headersSent) return;
    const payload = body === undefined ? '' : JSON.stringify(body);
    res.writeHead(status, {
      ...SECURITY_HEADERS,
      'Cache-Control': 'no-store',
      ...(payload ? { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': Buffer.byteLength(payload) } : {}),
      ...extraHeaders,
    });
    res.end(payload);
  };

  const server = http.createServer(async (req, res) => {
    const started = process.hrtime.bigint();
    let routeLabel = 'unmatched';
    let status = 500;
    try {
      const url = new URL(req.url, 'http://local');
      const { route, params, pathMatched } = router.match(req.method, url.pathname);
      if (!route) {
        req.resume();
        throw new ApiError(pathMatched ? 405 : 404, pathMatched ? 'method_not_allowed' : 'not_found', pathMatched ? 'Method not allowed' : 'Not found');
      }
      routeLabel = `${route.method} ${route.pattern}`;
      const ip = clientIp(req);
      const t = now();
      limiter.hit(`ip:${ip}`, 600, 60_000);

      let auth = null;
      const header = String(req.headers.authorization || '');
      if (header.startsWith('Bearer ')) auth = authenticateToken(db, header.slice(7).trim(), t);
      if (route.opts.auth) {
        if (!auth) throw unauthorized();
        if (route.opts.auth === 'full' && auth.scope !== 'full') throw forbidden('Finish account recovery by adding a passkey', 'recovery_incomplete');
      }
      const rate = route.opts.rate;
      if (rate) {
        const who = rate.by === 'account' && auth ? auth.accountId : ip;
        limiter.hit(`${rate.key}:${who}`, rate.limit, rate.windowMs);
      }

      const body = route.opts.raw ? null : await readJson(req);
      const ctx = { req, res, params, query: url.searchParams, body, auth, ip, now: t, limiter, config };
      const result = await route.handler(ctx);
      if (result && result.__streamed) {
        status = res.statusCode;
        return;
      }
      if (result && typeof result === 'object' && 'status' in result && 'body' in result) {
        status = result.status;
        send(res, result.status, result.body);
      } else {
        status = 200;
        send(res, 200, result ?? { ok: true });
      }
    } catch (err) {
      if (err instanceof ApiError) {
        status = err.status;
        const headers = err.status === 429 && err.details?.retryAfterSec ? { 'Retry-After': String(err.details.retryAfterSec) } : {};
        send(res, err.status, { error: { code: err.code, message: err.message, ...(err.details ? { details: err.details } : {}) } }, headers);
      } else {
        status = 500;
        logger.error('unhandled_error', { route: routeLabel, err: err?.message, stack: err?.stack?.split('\n').slice(0, 4).join(' | ') });
        send(res, 500, { error: { code: 'internal', message: 'Something went wrong' } });
      }
    } finally {
      const ms = Number(process.hrtime.bigint() - started) / 1e6;
      logger.debug('request', { route: routeLabel, status, ms: Math.round(ms) });
    }
  });

  server.on('upgrade', (req, socket, head) => {
    const url = new URL(req.url, 'http://local');
    if (url.pathname !== '/v1/ws') {
      socket.end('HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n');
      return;
    }
    try {
      limiter.hit(`ws:${clientIp(req)}`, 60, 60_000);
    } catch {
      socket.end('HTTP/1.1 429 Too Many Requests\r\nContent-Length: 0\r\n\r\n');
      return;
    }
    hub.handleUpgrade(req, socket, head);
  });

  let retentionTimer = null;
  const startRetention = () => {
    retentionTimer = setInterval(() => {
      try {
        runRetention(deps);
      } catch (e) {
        logger.error('retention_failed', { err: e.message });
      }
    }, config.retentionIntervalMs);
    retentionTimer.unref();
  };

  return {
    server,
    db,
    hub,
    config,
    limiter,
    deps,
    startRetention,
    listen(port = config.port, host = config.host) {
      return new Promise((resolve) => server.listen(port, host, () => resolve(server.address())));
    },
    async close() {
      if (retentionTimer) clearInterval(retentionTimer);
      hub.close();
      await new Promise((resolve) => server.close(() => resolve()));
      server.closeAllConnections?.();
      db.close();
    },
  };
}
