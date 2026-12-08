// Test harness: boots a real server on an ephemeral port with an in-memory
// database and a controllable clock.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { loadConfig } from '../../src/config.js';
import { createApp } from '../../src/app.js';
import { createLogger } from '../../src/lib/logger.js';
import { runRetention } from '../../src/jobs/retention.js';
import { SoftAuthenticator } from './softauthn.js';

export async function startServer(overrides = {}) {
  const clock = { t: Date.UTC(2026, 11, 8, 12, 0, 0) };
  const mediaDir = fs.mkdtempSync(path.join(os.tmpdir(), 'episto-media-'));
  const config = loadConfig({}, {
    dbPath: ':memory:',
    mediaDir,
    rpId: 'localhost',
    origins: ['http://localhost', 'android:apk-key-hash:TEST'],
    publicUrl: 'https://episto.test',
    allowDevPlaintext: true,
    logLevel: 'silent',
    rateLimitScale: 100,
    ...overrides,
  });
  const app = createApp(config, { now: () => clock.t, logger: createLogger('silent') });
  const addr = await app.listen(0, '127.0.0.1');
  const base = `http://127.0.0.1:${addr.port}`;
  return {
    app,
    base,
    clock,
    advance(ms) { clock.t += ms; },
    retention() { return runRetention(app.deps); },
    async close() {
      await app.close();
      fs.rmSync(mediaDir, { recursive: true, force: true });
    },
  };
}

export async function call(base, method, p, { token, body, headers = {}, raw } = {}) {
  const res = await fetch(base + p, {
    method,
    headers: {
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      ...(body !== undefined ? { 'content-type': 'application/json' } : {}),
      ...headers,
    },
    body: raw ?? (body !== undefined ? JSON.stringify(body) : undefined),
  });
  const type = res.headers.get('content-type') || '';
  const data = type.includes('json') ? await res.json() : Buffer.from(await res.arrayBuffer());
  return { status: res.status, body: data, headers: res.headers };
}

/** A user session bound to one server, with helpers for common calls. */
export class User {
  constructor(srv, { token, account, deviceId, recoveryCodes, authenticator }) {
    Object.assign(this, { srv, token, account, deviceId, recoveryCodes, authenticator });
    this.id = account.id;
  }
  req(method, p, body, extra = {}) {
    return call(this.srv.base, method, p, { token: this.token, body, ...extra });
  }
  get(p) { return this.req('GET', p); }
  post(p, body = {}) { return this.req('POST', p, body); }
  patch(p, body = {}) { return this.req('PATCH', p, body); }
  put(p, body = {}) { return this.req('PUT', p, body); }
  del(p) { return this.req('DELETE', p); }
}

export async function register(srv, username, { displayName, authenticator = new SoftAuthenticator({ origin: 'http://localhost' }) } = {}) {
  const opts = await call(srv.base, 'POST', '/v1/auth/register/options', { body: { username, displayName: displayName ?? username } });
  if (opts.status !== 200) throw new Error(`options failed: ${JSON.stringify(opts.body)}`);
  const credential = authenticator.register(opts.body.publicKey);
  const res = await call(srv.base, 'POST', '/v1/auth/register/verify', { body: { credential, deviceName: `${username}-phone`, platform: 'android' } });
  if (res.status !== 201) throw new Error(`verify failed: ${JSON.stringify(res.body)}`);
  return new User(srv, { ...res.body, authenticator });
}

export async function connectPair(a, b) {
  const r1 = await a.post('/v1/connections/requests', { accountId: b.id });
  if (r1.status !== 200) throw new Error(JSON.stringify(r1.body));
  const r2 = await b.post(`/v1/connections/requests/${a.id}/accept`);
  if (r2.status !== 200) throw new Error(JSON.stringify(r2.body));
}

/** Opens an authenticated WebSocket and records events. */
export function openSocket(srv, token) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(srv.base.replace('http', 'ws') + '/v1/ws');
    const events = [];
    const waiters = [];
    const client = {
      ws,
      events,
      closed: null,
      waitFor(event, pred = () => true, timeoutMs = 2000) {
        const found = events.find((e) => e.event === event && pred(e.data));
        if (found) return Promise.resolve(found.data);
        return new Promise((res, rej) => {
          const w = { event, pred, res };
          waiters.push(w);
          setTimeout(() => {
            const i = waiters.indexOf(w);
            if (i >= 0) {
              waiters.splice(i, 1);
              rej(new Error(`timed out waiting for ${event}`));
            }
          }, timeoutMs);
        });
      },
      count(event) { return events.filter((e) => e.event === event).length; },
      send(obj) { ws.send(JSON.stringify(obj)); },
      close() { ws.close(); },
    };
    ws.addEventListener('open', () => ws.send(JSON.stringify({ type: 'auth', token })));
    ws.addEventListener('message', (m) => {
      const msg = JSON.parse(m.data);
      if (msg.type === 'ready') return resolve(client);
      if (msg.type !== 'event') { events.push({ event: `_${msg.type}`, data: msg }); return; }
      events.push(msg);
      for (const w of [...waiters]) {
        if (w.event === msg.event && w.pred(msg.data)) {
          waiters.splice(waiters.indexOf(w), 1);
          w.res(msg.data);
        }
      }
    });
    ws.addEventListener('close', (e) => {
      client.closed = e.code;
      reject(new Error(`socket closed ${e.code}`));
    });
    ws.addEventListener('error', () => {});
  });
}

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

export const b64 = (s) => Buffer.from(s).toString('base64');

let counter = 0;
export const cmid = () => `cm${Date.now().toString(36)}${(counter++).toString(36)}xx`;

// 1×1 PNG
export const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64');
