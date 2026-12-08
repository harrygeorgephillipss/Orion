// The only HTML the server renders: a status page at "/" and landing pages
// for shared profile links ("/u/<username>"). No scripts, no account data —
// a landing page never says whether an account exists, so it can't be used
// to probe for people from the open web.
import fs from 'node:fs';
import { USERNAME_RE, normalizeUsername } from '../lib/usernames.js';
import { normalizeEpistoId } from '../lib/security.js';

const VERSION = JSON.parse(fs.readFileSync(new URL('../../package.json', import.meta.url), 'utf8')).version;

const HTML_HEADERS = {
  'Content-Type': 'text/html; charset=utf-8',
  'Cache-Control': 'no-store',
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'X-Frame-Options': 'DENY',
  'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
};

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

const MARK = `<svg width="56" height="56" viewBox="0 0 48 48" aria-hidden="true">
  <path d="M38.72,32.5 A17,17 0 1,0 32.5,38.72" fill="none" stroke="#fff" stroke-width="3.2" stroke-linecap="round"/>
  <path d="M31.79,28.5 A9,9 0 1,0 28.5,31.79" fill="none" stroke="#8E8E93" stroke-width="3.2" stroke-linecap="round"/>
  <circle cx="24" cy="24" r="2.6" fill="#fff"/>
</svg>`;

function page(title, inner) {
  return `<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>${esc(title)}</title>
<style>
  :root { color-scheme: dark; }
  * { box-sizing: border-box; }
  body { margin: 0; min-height: 100vh; display: grid; place-items: center; padding: 32px 20px;
         background: #000; color: #fff; font: 16px/1.5 Inter, -apple-system, "Segoe UI", Roboto, sans-serif; }
  main { width: 100%; max-width: 420px; text-align: center; }
  h1 { font-size: 26px; font-weight: 700; letter-spacing: -0.01em; margin: 20px 0 8px; }
  p { color: #8E8E93; margin: 0 0 16px; }
  .btn { display: block; margin: 24px 0 12px; padding: 15px 20px; border-radius: 14px; background: #fff; color: #000;
         font-weight: 600; text-decoration: none; }
  .small { font-size: 13px; color: #636366; }
  ul { list-style: none; padding: 0; margin: 24px 0; text-align: left; border: 1px solid #1F1F22; border-radius: 16px; overflow: hidden; }
  li { display: flex; gap: 12px; padding: 14px 16px; border-top: 1px solid #1F1F22; }
  li:first-child { border-top: 0; }
  li b { display: block; font-weight: 600; }
  li span { color: #8E8E93; font-size: 14px; }
  .dot { flex: none; width: 10px; height: 10px; margin-top: 7px; border-radius: 50%; background: #636366; }
  .ok { background: #30D158; }
  .warn { background: #E5484D; }
  code { font: 13px ui-monospace, Menlo, monospace; color: #C7C7CC; }
</style></head>
<body><main>${MARK}${inner}</main></body></html>`;
}

function sendHtml(ctx, status, html) {
  ctx.res.writeHead(status, { ...HTML_HEADERS, 'Content-Length': Buffer.byteLength(html) });
  ctx.res.end(html);
  return { __streamed: true };
}

/** Accepts "harry", "@harry" or an Episto ID; returns the canonical handle or null. */
export function parseHandle(raw) {
  const id = normalizeEpistoId(raw);
  if (id) return id;
  const u = normalizeUsername(String(raw));
  return u.length >= 3 && u.length <= 30 && USERNAME_RE.test(u) ? u : null;
}

function statusItems(config) {
  const items = [];
  const apkOrigin = config.origins.some((o) => o.startsWith('android:apk-key-hash:'));
  const passkeysReady = config.androidPackage && config.androidCertFingerprints.length > 0 && apkOrigin;
  items.push(passkeysReady
    ? ['ok', 'Passkeys for Android', `Ready for ${config.androidPackage} on ${config.rpId}`]
    : ['warn', 'Passkeys for Android', 'Set EPISTO_ANDROID_PACKAGE, EPISTO_ANDROID_CERT_SHA256 and an android:apk-key-hash origin in EPISTO_ORIGINS']);
  items.push(config.allowDevPlaintext
    ? ['warn', 'Messages', 'Development envelope is on: messages are NOT end-to-end encrypted and the server can read them']
    : ['ok', 'Messages', 'Only MLS ciphertext is accepted']);
  items.push(config.livekit.url && config.livekit.apiKey && config.livekit.apiSecret
    ? ['ok', 'Calls', 'LiveKit is configured (the app has no calling client yet)']
    : ['', 'Calls', 'Not configured — LIVEKIT_URL, LIVEKIT_API_KEY, LIVEKIT_API_SECRET']);
  return items;
}

export function registerWebRoutes(router, { config }) {
  router.get('/', (ctx) => {
    const base = config.publicUrl.replace(/\/$/, '');
    const details = config.env === 'production'
      ? ''
      : `<ul>${statusItems(config).map(([cls, title, text]) =>
          `<li><i class="dot ${cls}"></i><div><b>${esc(title)}</b><span>${esc(text)}</span></div></li>`).join('')}</ul>`;
    return sendHtml(ctx, 200, page('EPISTO server', `
      <h1>EPISTO server is running</h1>
      <p>Version ${esc(VERSION)}. Enter this address in the app:</p>
      <p><code>${esc(base)}</code></p>
      ${details}
      <p class="small">This page shows no account data.</p>`));
  }, { auth: false });

  router.get('/u/:handle', (ctx) => {
    const handle = parseHandle(ctx.params.handle);
    if (!handle) {
      return sendHtml(ctx, 404, page('Link not valid · EPISTO', `
        <h1>This link isn't valid</h1>
        <p>Check the address and try again.</p>`));
    }
    const shown = handle.startsWith('EPI-') ? handle : `@${handle}`;
    return sendHtml(ctx, 200, page(`${shown} on EPISTO`, `
      <h1>${esc(shown)} on EPISTO</h1>
      <p>Open this profile in the EPISTO app to connect or send a message.</p>
      <a class="btn" href="episto://open/u/${encodeURIComponent(handle)}">Open in EPISTO</a>
      <p class="small">EPISTO is in early testing and isn't in app stores yet. Ask the person who shared this link how to get the app.</p>`));
  }, { auth: false, rate: { key: 'web', limit: 60, windowMs: 60_000 } });
}
