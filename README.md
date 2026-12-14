# EPISTO

A messaging and social app without phone numbers. You sign in with a
passkey (or, on phones that can't make one, a key kept in the phone's secure
storage), people find you by a username you can change or by a permanent
Episto ID (`EPI-82K9-X7P4`), and discovery runs on shared interests instead
of your contact list.

This repository holds the backend (`server/`) and the Android-first Flutter
app (`app/`). It is an early build: read **[What works today](#what-works-today)**
before showing it to anyone.

## What works today

| Area | Status |
|---|---|
| The server | Runs free on Cloudflare (one SQLite Durable Object: data kept, never sleeps) or on Node. Same tests on both — see [DEPLOYMENT](docs/DEPLOYMENT.md) |
| Sign-up and sign-in: passkey, or a device key on phones without one; recovery codes, sessions and devices | Server tested; device-key sign-up, quiet renewal and sign-out tested on the emulator against the Cloudflare build. Passkeys not yet tried on a real phone |
| Chats: one-to-one, groups, requests, receipts, typing, replies | Working, **but not end-to-end encrypted yet**. Messages travel over HTTPS in a labelled development format the server can read. The app says so in every chat. |
| End-to-end encryption (MLS, RFC 9420) | Server side built and tested. The app's MLS client is the next milestone. |
| Stories (text and photo), audiences, expiry, viewers, polls, replies | Working. Expiry and audiences are enforced by the server; the app offers three of the five audiences so far. |
| Notes, Discover, Circles, profiles, privacy settings, export, delete account | Working |
| Calls | Server signalling and LiveKit tokens built and tested. The app has no calling client yet — it never pretends to ring anyone. |
| Photos, videos, view once, documents, voice messages | Working on the phone and through the server (plain files over HTTPS, **not end-to-end encrypted**; kept 30 days) |
| Stickers: your own (made from photos) and EPISTO's twelve | Working on the phone and through the server |
| App lock: EPISTO's own PIN, optional fingerprint | Working (PIN emulator tested; fingerprint not yet tried on a real phone). Not encryption: see [SECURITY](docs/SECURITY.md#app-lock) |
| Notifications | While the app is running, previews off by default. Push is not built yet |
| Vault/Drafts/Memories | Not built yet |

The full, honest list is in **[docs/FEATURE_STATUS.md](docs/FEATURE_STATUS.md)**.

Without a server, the app runs **on the phone only**: everything you do is
saved on the phone (a SQLite database and files in the app's private storage),
and the other people are samples that reply. Nothing is sent anywhere, and the
app says so on every screen.

## Repository layout

```
server/      backend: one core, run by Node 22 (node:sqlite) or a Cloudflare Worker
  src/       HTTP API, WebSocket hub, WebAuthn verifier, MLS delivery service
  test/      93 end-to-end tests (software passkey authenticator), on Node and workerd
  tool/      smoke.mjs: checks a deployed server from outside
app/         Flutter app (Android first)
  lib/       design system, repositories (server + on-phone), screens
  android/   only the customised Android files; the rest is generated in CI
  tool/      CI helpers (Gradle settings, APK re-signing, emulator driver)
brand/       logo and icon sources
docs/        architecture, security, deployment, status, API, decisions
.github/     CI: server tests (Node, workerd), APK build and emulator checks, live server check
deploy/      server-url.txt: the deployed address, built into the APK
render.yaml  Render Blueprint (Node; the free plan loses data)
```

## Building without a computer

Everything builds in GitHub Actions, so a phone is enough:

1. **Server** — connect this repository to a free Cloudflare account (Workers
   & Pages → Import a repository, root directory `server`). It redeploys on
   every push and keeps its data.
2. **Address** — put the server's address in `deploy/server-url.txt`: the
   *Live server check* workflow tests it and the APK is built with it.
3. **APK** — the *Android APK* workflow builds on every push and publishes a
   pre-release; re-sign it with the EPISTO key (`app/tool/apk_sign.py`).

Step-by-step instructions: **[docs/DEPLOYMENT.md](docs/DEPLOYMENT.md)**.

## Running the server locally

```sh
cd server
npm test                 # 93 tests, about 20 seconds
npm run dev              # http://localhost:8080 with the development message format allowed
```

Node 22.13 or newer; nothing to install for the Node server. `npm install`
adds wrangler for the Cloudflare build (`npm run worker:dev`).

## Documentation

- [Feature status](docs/FEATURE_STATUS.md) — operational / partial / awaiting configuration / not built
- [Security](docs/SECURITY.md) — threat model, what the server can and cannot see, keys, recovery
- [Architecture](docs/ARCHITECTURE.md) — components and how a message, a Story and a call flow
- [Deployment](docs/DEPLOYMENT.md) — server, signing key, APK, passkeys, calls
- [API](docs/API.md) — HTTP endpoints and realtime events
- [Roadmap](docs/ROADMAP.md) — what comes next, in order
- [Decisions](docs/adr/) — why MLS/OpenMLS, passkeys, LiveKit and SQLite

## Licences

The server and app code are unlicensed (all rights reserved) until you choose
a licence. Bundled third-party assets: the Inter typeface (SIL Open Font
Licence, `app/assets/fonts/OFL.txt`). Flutter packages are fetched at build
time under their own licences.
