// Cloudflare adapter: a Worker that hands every request to one Durable Object,
// which holds the whole server: SQLite (accounts, messages, media parts),
// WebSockets and the retention job (an alarm). Everything else is core.js,
// shared with the Node server (app.js).
//
// One object is plenty for a group of friends (it handles hundreds of
// requests a second) and keeps every query on one database. Free plan limits
// (Durable Objects, December 2026): 100,000 requests a day, 5 GB stored.
import { DurableObject } from 'cloudflare:workers';
import { loadConfig, apkKeyHashOrigin } from './config.js';
import { createCore, SECURITY_HEADERS, MAX_JSON_BYTES, parseJsonObject, payloadTooLarge } from './core.js';
import { DurableDatabase } from './db/durable.js';
import { SqlMediaStore } from './media/sql-store.js';
import { DurableHub } from './ws/durable-hub.js';
import { createLogger } from './lib/logger.js';

const MAX_WS_MESSAGE = 64 * 1024;
const AUTH_TIMEOUT_MS = 10_000;
// The test clock starts here, as the Node test harness's does.
const TEST_EPOCH = Date.UTC(2026, 11, 8, 12, 0, 0);

const isLocal = (host) => host === '127.0.0.1' || host === 'localhost' || host === '[::1]';

/** Test mode: only with EPISTO_TEST_MODE=true *and* on a local address. */
const testMode = (env, url) => env.EPISTO_TEST_MODE === 'true' && isLocal(url.hostname);

async function readLimited(request, limit) {
  if (!request.body) return new Uint8Array(0);
  const declared = Number(request.headers.get('content-length') || 0);
  if (declared > limit) throw payloadTooLarge();
  const reader = request.body.getReader();
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > limit) {
      reader.cancel().catch(() => {});
      throw payloadTooLarge();
    }
    chunks.push(value);
  }
  const out = new Uint8Array(size);
  let off = 0;
  for (const c of chunks) {
    out.set(c, off);
    off += c.length;
  }
  return out;
}

async function readJson(request) {
  if (request.method === 'GET' || request.method === 'DELETE') return {};
  const bytes = await readLimited(request, MAX_JSON_BYTES);
  return parseJsonObject(request.headers.get('content-type'), new TextDecoder().decode(bytes));
}

function toResponse(result) {
  if (result.type === 'response') return result.response;
  if (result.type === 'html') return new Response(result.html, { status: result.status, headers: result.headers });
  const payload = result.body === undefined ? null : JSON.stringify(result.body);
  return new Response(payload, {
    status: result.status,
    headers: {
      ...SECURITY_HEADERS,
      'Cache-Control': 'no-store',
      ...(payload ? { 'Content-Type': 'application/json; charset=utf-8' } : {}),
      ...result.headers,
    },
  });
}

export class EpistoServer extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.env = env;
    this.logger = createLogger(env.EPISTO_LOG_LEVEL || 'info');
    this.config = loadConfig(env);
    this.configuredOrigin = !!(env.EPISTO_RP_ID || env.EPISTO_PUBLIC_URL);
    this.db = new DurableDatabase(ctx.storage, { logger: this.logger });
    this.media = new SqlMediaStore(ctx.storage.sql);
    this.hub = new DurableHub(ctx);
    // The test clock is kept in storage so it survives the object being
    // evicted between test steps. In production it is never set.
    const stored = this.db.meta('test_clock');
    this.testClock = stored === null ? null : Number(stored);
    const overrides = this.db.meta('test_config');
    if (overrides) {
      Object.assign(this.config, JSON.parse(overrides));
      this.configuredOrigin = true;
    }
    this.core = createCore(this.config, {
      db: this.db, hub: this.hub, media: this.media, now: () => this.testClock ?? Date.now(), logger: this.logger,
    });
    ctx.blockConcurrencyWhile(async () => {
      if ((await ctx.storage.getAlarm()) === null) await ctx.storage.setAlarm(Date.now() + this.config.retentionIntervalMs);
    });
  }

  /**
   * Without EPISTO_RP_ID / EPISTO_PUBLIC_URL, the server takes its address
   * from the first request: https://episto.<you>.workers.dev. Passkeys are
   * bound to that address.
   */
  adoptOrigin(url) {
    if (this.configuredOrigin || this.config.__originAdopted) return;
    const fps = this.config.androidCertFingerprints;
    this.config.rpId = url.hostname;
    this.config.publicUrl = url.origin;
    this.config.origins = [...new Set([url.origin, ...fps.map(apkKeyHashOrigin)])];
    this.config.__originAdopted = true;
  }

  async fetch(request) {
    const url = new URL(request.url);
    this.adoptOrigin(url);
    // A plain request to /v1/ws falls through to the router (404), as on Node.
    const isUpgrade = (request.headers.get('upgrade') || '').toLowerCase() === 'websocket';
    if (url.pathname === '/v1/ws' && isUpgrade) return this.upgrade(request);
    if (url.pathname.startsWith('/__test/')) {
      return testMode(this.env, url) ? this.testHook(request, url) : toResponse({ type: 'json', status: 404, body: { error: { code: 'not_found', message: 'Not found' } }, headers: {} });
    }
    const { result } = await this.core.handle({
      method: request.method,
      pathname: url.pathname,
      query: url.searchParams,
      header: (name) => request.headers.get(name) ?? undefined,
      ip: request.headers.get('cf-connecting-ip') || 'unknown',
      readJson: () => readJson(request),
      discard: () => {},
      platform: { request },
    });
    return toResponse(result);
  }

  upgrade(request) {
    const origin = request.headers.get('origin');
    const allowed = this.config.origins.filter((o) => o.startsWith('http'));
    if (origin && !allowed.includes(origin)) return new Response(null, { status: 403 });
    try {
      this.core.limiter.hit(`ws:${request.headers.get('cf-connecting-ip') || 'unknown'}`, 60, 60_000);
    } catch {
      return new Response(null, { status: 429 });
    }
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment({ openedAt: Date.now() });
    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws, message) {
    const text = typeof message === 'string' ? message : new TextDecoder().decode(message);
    if (text.length > MAX_WS_MESSAGE) return ws.close(1009, 'message too big');
    let msg;
    try {
      msg = JSON.parse(text);
    } catch {
      return ws.close(1007, 'invalid json');
    }
    const att = ws.deserializeAttachment() || {};
    if (!att.identity) {
      if (msg?.type !== 'auth' || typeof msg.token !== 'string') return ws.close(4001, 'auth required');
      const identity = this.core.authenticate(msg.token);
      if (!identity) return ws.close(4003, 'invalid session');
      ws.serializeAttachment({ ...att, identity });
      ws.send(JSON.stringify({ type: 'ready', accountId: identity.accountId, deviceId: identity.deviceId }));
      return;
    }
    if (msg?.type === 'ping') return ws.send(JSON.stringify({ type: 'pong', t: Date.now() }));
    try {
      this.core.onClientMessage(att.identity, msg);
    } catch (e) {
      ws.send(JSON.stringify({ type: 'error', code: e.code || 'bad_message' }));
    }
  }

  async webSocketClose(ws, code, reason) {
    try {
      ws.close(code === 1005 || code === 1006 ? 1000 : code, reason);
    } catch {
      // already closed
    }
  }

  async webSocketError() {}

  async alarm() {
    try {
      const stats = this.core.retention();
      this.logger.debug('retention', stats);
    } catch (e) {
      this.logger.error('retention_failed', { err: e.message });
    }
    // Sockets that never signed in.
    const cutoff = Date.now() - AUTH_TIMEOUT_MS;
    for (const ws of this.ctx.getWebSockets()) {
      const att = ws.deserializeAttachment() || {};
      if (!att.identity && (att.openedAt ?? 0) < cutoff) {
        try {
          ws.close(4001, 'auth timeout');
        } catch {
          // already closed
        }
      }
    }
    await this.ctx.storage.setAlarm(Date.now() + this.config.retentionIntervalMs);
  }

  // ── Test hooks (EPISTO_TEST_MODE on a local address only) ───────────────
  async testHook(request, url) {
    const json = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
    const body = request.method === 'POST' ? await request.json().catch(() => ({})) : {};
    switch (url.pathname) {
      case '/__test/start': {
        this.testClock = TEST_EPOCH;
        this.db.setMeta('test_clock', this.testClock);
        if (body.config && typeof body.config === 'object') {
          Object.assign(this.config, body.config);
          this.configuredOrigin = true;
          this.core.limiter.scale = this.config.rateLimitScale;
          this.db.setMeta('test_config', JSON.stringify(body.config));
        }
        return json({ t: this.testClock });
      }
      case '/__test/advance':
        this.testClock = (this.testClock ?? Date.now()) + Number(body.ms || 0);
        this.db.setMeta('test_clock', this.testClock);
        return json({ t: this.testClock });
      case '/__test/retention':
        return json(this.core.retention());
      case '/__test/info':
        return json({ foreignKeys: this.db.foreignKeys, mediaBytes: this.media.bytes(), sockets: this.ctx.getWebSockets().length });
      default:
        return json({ error: 'unknown hook' }, 404);
    }
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    let name = 'main';
    if (testMode(env, url)) {
      // /__t/<name>/… → a fresh, separate server per test suite.
      const m = /^\/__t\/([A-Za-z0-9_-]{1,64})(\/.*)?$/.exec(url.pathname);
      if (m) {
        name = `test-${m[1]}`;
        url.pathname = m[2] || '/';
        request = new Request(url, request);
      }
    }
    return env.EPISTO.get(env.EPISTO.idFromName(name)).fetch(request);
  },
};
