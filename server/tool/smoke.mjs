#!/usr/bin/env node
// Checks a deployed EPISTO server from the outside, the way the app uses it:
// two throwaway accounts (device keys), a connection, a message delivered live
// over the WebSocket, an attachment, a quiet session renewal; then both
// accounts are deleted again.
//
//   node tool/smoke.mjs https://episto.<you>.workers.dev [certificate SHA-256]
//
// Exits non-zero on the first thing that doesn't work.
import crypto from 'node:crypto';

const base = String(process.argv[2] || '').trim().replace(/\/+$/, '');
const cert = String(process.argv[3] || '').trim().toUpperCase();
if (!/^https?:\/\//.test(base)) {
  console.error('usage: node tool/smoke.mjs https://episto.<you>.workers.dev [certificate SHA-256]');
  process.exit(2);
}

const ok = (msg) => console.log(`✓ ${msg}`);
const fail = (msg) => {
  console.log(`✗ ${msg}`);
  process.exitCode = 1;
  throw new Error(msg);
};

async function call(method, path, { token, body, raw, type } = {}) {
  const res = await fetch(base + path, {
    method,
    headers: {
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      ...(body !== undefined ? { 'content-type': 'application/json' } : {}),
      ...(type ? { 'content-type': type } : {}),
    },
    body: raw ?? (body !== undefined ? JSON.stringify(body) : undefined),
  });
  const ct = res.headers.get('content-type') || '';
  const data = ct.includes('json') ? await res.json() : Buffer.from(await res.arrayBuffer());
  return { status: res.status, body: data, headers: res.headers };
}

const tag = Date.now().toString(36) + crypto.randomBytes(2).toString('hex');
const key = () => crypto.randomBytes(32).toString('base64url');
const envelope = (obj) => Buffer.from(JSON.stringify({ v: 1, ...obj })).toString('base64');
const made = [];

async function signUp(name) {
  const deviceKey = key();
  const r = await call('POST', '/v1/auth/device/register', {
    body: { username: `${name}${tag}`, displayName: `Smoke ${name}`, deviceKey, deviceName: 'smoke test', platform: 'test' },
  });
  if (r.status !== 201) fail(`sign up without a passkey (${r.status}: ${JSON.stringify(r.body)})`);
  const u = { token: r.body.token, id: r.body.account.id, username: r.body.account.username, deviceId: r.body.deviceId, deviceKey };
  made.push(u);
  return u;
}

function socket(token) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(base.replace(/^http/, 'ws') + '/v1/ws');
    const events = [];
    const waiters = [];
    const timer = setTimeout(() => reject(new Error('WebSocket did not get ready in 15 s')), 15_000);
    ws.addEventListener('open', () => ws.send(JSON.stringify({ type: 'auth', token })));
    ws.addEventListener('message', (m) => {
      const msg = JSON.parse(m.data);
      if (msg.type === 'ready') {
        clearTimeout(timer);
        resolve({
          ws,
          waitFor(event, pred, ms = 15_000) {
            const hit = events.find((e) => e.event === event && pred(e.data));
            if (hit) return Promise.resolve(hit.data);
            return new Promise((res, rej) => {
              const w = { event, pred, res };
              waiters.push(w);
              setTimeout(() => rej(new Error(`no ${event} within ${ms / 1000} s`)), ms);
            });
          },
        });
        return;
      }
      if (msg.type !== 'event') return;
      events.push(msg);
      for (const w of [...waiters]) {
        if (w.event === msg.event && w.pred(msg.data)) {
          waiters.splice(waiters.indexOf(w), 1);
          w.res(msg.data);
        }
      }
    });
    ws.addEventListener('close', (e) => reject(new Error(`WebSocket closed (${e.code})`)));
    ws.addEventListener('error', () => {});
  });
}

async function main() {
  console.log(`EPISTO server check: ${base}`);
  const health = await call('GET', '/healthz');
  if (health.status !== 200 || !health.body.ok) fail(`/healthz (${health.status})`);
  ok(`running, version ${health.body.version}`);

  const links = await call('GET', '/.well-known/assetlinks.json');
  const stmt = Array.isArray(links.body) ? links.body.find((s) => s?.target?.package_name === 'app.episto') : null;
  if (!stmt) fail('Digital Asset Links do not list app.episto (passkeys would not work)');
  if (cert && !stmt.target.sha256_cert_fingerprints.includes(cert)) fail(`Digital Asset Links do not list the certificate ${cert}`);
  ok('passkeys: app.episto and its certificate are listed in /.well-known/assetlinks.json');

  const page = await call('GET', '/');
  if (page.status !== 200) fail(`status page (${page.status})`);
  ok('status page');

  const a = await signUp('smokea');
  const b = await signUp('smokeb');
  ok('two accounts signed up without passkeys');

  const req = await call('POST', '/v1/connections/requests', { token: b.token, body: { accountId: a.id } });
  if (req.status !== 200) fail(`connection request (${req.status})`);
  const acc = await call('POST', `/v1/connections/requests/${b.id}/accept`, { token: a.token });
  if (acc.status !== 200) fail(`accept (${acc.status})`);
  ok('connected');

  const conv = (await call('POST', '/v1/conversations/direct', { token: a.token, body: { accountId: b.id } })).body.conversation;
  if (!conv?.id) fail('open a chat');
  const live = await socket(b.token);
  ok('WebSocket signed in');

  const text = `hello ${tag}`;
  const sent = await call('POST', `/v1/conversations/${conv.id}/messages`, {
    token: a.token,
    body: { clientMsgId: `cm${tag}0000`, kind: 'application', scheme: 'dev-plain-v0', ciphertext: envelope({ kind: 'text', text }) },
  });
  if (sent.status !== 201) fail(`send a message (${sent.status}: ${JSON.stringify(sent.body)})`);
  await live.waitFor('message.new', (d) => d.id === sent.body.message.id);
  ok('message delivered live over the WebSocket');

  const bytes = crypto.randomBytes(1536 * 1024);
  const up = await call('POST', `/v1/media?purpose=message&conversationId=${conv.id}`, { token: a.token, raw: bytes, type: 'application/octet-stream' });
  if (up.status !== 201) fail(`upload an attachment (${up.status}: ${JSON.stringify(up.body)})`);
  const down = await call('GET', `/v1/media/${up.body.media.id}`, { token: b.token });
  if (down.status !== 200 || crypto.createHash('sha256').update(down.body).digest('hex') !== crypto.createHash('sha256').update(bytes).digest('hex')) {
    fail(`download the attachment (${down.status})`);
  }
  ok('1.5 MB attachment uploaded and downloaded intact');

  const renew = await call('POST', '/v1/auth/device/login', { body: { deviceId: a.deviceId, deviceKey: a.deviceKey } });
  if (renew.status !== 200) fail(`quiet session renewal (${renew.status})`);
  ok('session renewed with the device key');
  live.ws.close();
}

async function cleanUp() {
  for (const u of made) {
    const r = await call('POST', '/v1/me/delete', { token: u.token, body: { confirmUsername: u.username } }).catch(() => ({ status: 0 }));
    if (r.status !== 200) console.log(`! could not delete the test account @${u.username} (${r.status})`);
  }
  if (made.length) ok(`test accounts deleted (${made.length})`);
}

try {
  await main();
} catch (e) {
  if (!process.exitCode) {
    console.log(`✗ ${e.message}`);
    process.exitCode = 1;
  }
} finally {
  await cleanUp();
  console.log(process.exitCode ? 'Something is not working (see ✗ above).' : 'Everything works.');
  setTimeout(() => process.exit(process.exitCode || 0), 100);
}
