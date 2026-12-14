// Node adapter: node:http + node:sqlite + media files on disk + the built-in
// WebSocket server. Everything else lives in core.js, shared with the
// Cloudflare Worker (worker.js).
import http from 'node:http';
import { Database } from './db/database.js';
import { FsMediaStore } from './media/fs-store.js';
import { Hub } from './ws/hub.js';
import { createLogger } from './lib/logger.js';
import { createCore, SECURITY_HEADERS, MAX_JSON_BYTES, parseJsonObject, payloadTooLarge } from './core.js';

function readJson(req) {
  return new Promise((resolve, reject) => {
    if (req.method === 'GET' || req.method === 'DELETE') {
      req.resume();
      return resolve({});
    }
    let size = 0;
    const chunks = [];
    req.on('data', (c) => {
      size += c.length;
      if (size > MAX_JSON_BYTES) {
        reject(payloadTooLarge());
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => {
      try {
        resolve(parseJsonObject(req.headers['content-type'], size === 0 ? '' : Buffer.concat(chunks).toString('utf8')));
      } catch (e) {
        reject(e);
      }
    });
    req.on('error', reject);
  });
}

export function createApp(config, { now = () => Date.now(), logger = createLogger(config.logLevel) } = {}) {
  const db = new Database(config.dbPath);
  const media = new FsMediaStore(config.mediaDir);
  let core = null;
  const hub = new Hub({
    authenticate: (token) => core.authenticate(token),
    onClientMessage: (identity, msg) => core.onClientMessage(identity, msg),
    logger,
    allowedOrigins: config.origins.filter((o) => o.startsWith('http')),
  });
  core = createCore(config, { db, hub, media, now, logger });
  const { deps, limiter } = core;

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

  const write = (res, result) => {
    if (res.headersSent) return;
    if (result.type === 'html') {
      res.writeHead(result.status, { ...result.headers, 'Content-Length': Buffer.byteLength(result.html) });
      res.end(result.html);
      return;
    }
    const payload = result.body === undefined ? '' : JSON.stringify(result.body);
    res.writeHead(result.status, {
      ...SECURITY_HEADERS,
      'Cache-Control': 'no-store',
      ...(payload ? { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': Buffer.byteLength(payload) } : {}),
      ...result.headers,
    });
    res.end(payload);
  };

  const server = http.createServer(async (req, res) => {
    const started = process.hrtime.bigint();
    const url = new URL(req.url, 'http://local');
    const { route, result } = await core.handle({
      method: req.method,
      pathname: url.pathname,
      query: url.searchParams,
      header: (name) => req.headers[name],
      ip: clientIp(req),
      readJson: () => readJson(req),
      discard: () => req.resume(),
      platform: { req, res },
    });
    if (result.type === 'streamed') {
      // The handler wrote the response itself (media downloads).
    } else {
      // An upload rejected before its body was read: drain it so the
      // connection can be reused.
      if (!req.complete && !req.destroyed) req.resume();
      write(res, result);
    }
    const ms = Number(process.hrtime.bigint() - started) / 1e6;
    logger.debug('request', { route, status: res.statusCode, ms: Math.round(ms) });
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
        core.retention();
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
    core,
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
