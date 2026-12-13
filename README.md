# EPISTO

A messaging and social app without phone numbers. You sign in with a
passkey, people find you by a username you can change or by a permanent
Episto ID (`EPI-82K9-X7P4`), and discovery runs on shared interests instead
of your contact list.

This repository holds the backend (`server/`) and the Android-first Flutter
app (`app/`). It is an early build: read **[What works today](#what-works-today)**
before showing it to anyone.

## What works today

| Area | Status |
|---|---|
| Passkey sign-up and sign-in, recovery codes, sessions and devices | Server tested end to end. Needs a deployed server and a stable signing key before it works on a phone — see [DEPLOYMENT](docs/DEPLOYMENT.md) |
| Chats: one-to-one, groups, requests, receipts, typing, replies | Working, **but not end-to-end encrypted yet**. Messages use a labelled development format the server can read. The app says so in every chat. |
| End-to-end encryption (MLS, RFC 9420) | Server side built and tested. The app's MLS client is the next milestone. |
| Stories (text and photo), audiences, expiry, viewers, polls, replies | Working. Expiry and audiences are enforced by the server; the app offers three of the five audiences so far. |
| Notes, Discover, Circles, profiles, privacy settings, export, delete account | Working |
| Calls | Server signalling and LiveKit tokens built and tested. The app has no calling client yet — it never pretends to ring anyone. |
| Photos, videos, view once, documents, voice messages | Working on this phone (no server). With a server they wait for encrypted upload |
| Stickers: your own (made from photos) and EPISTO's twelve | Working on this phone (no server). With a server they wait for encrypted upload |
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
server/      Node.js 22 backend — no runtime dependencies (node:sqlite, node:crypto)
  src/       HTTP API, WebSocket hub, WebAuthn verifier, MLS delivery service
  test/      78 end-to-end tests with a software passkey authenticator
app/         Flutter app (Android first)
  lib/       design system, repositories (server + on-phone), screens
  android/   only the customised Android files; the rest is generated in CI
  tool/      CI helpers (Gradle settings, APK re-signing, emulator driver)
brand/       logo and icon sources
docs/        architecture, security, deployment, status, API, decisions
.github/     CI: server tests, APK build, one-time signing key
render.yaml  one-click server deployment on Render
```

## Building without a computer

Everything builds in GitHub Actions, so a phone is enough:

1. **Server** — deploy with `render.yaml` on Render (free to try; data is wiped when it sleeps, see below).
2. **Signing key** — run the *Create signing key* workflow once and save its two values as repository secrets.
3. **APK** — the *Android APK* workflow builds on every push to `main`. Download `episto-apk` from the run and install it.
4. **Passkeys** — paste the fingerprint the APK workflow prints into the server's `EPISTO_ANDROID_CERT_SHA256` setting.

Step-by-step instructions, including what to tap on GitHub and Render:
**[docs/DEPLOYMENT.md](docs/DEPLOYMENT.md)**.

> **Render's free plan forgets everything** when the service sleeps (15 idle
> minutes) or redeploys. Use it for a first look; for real testing use a paid
> instance with a disk. Details in DEPLOYMENT.

## Running the server locally

```sh
cd server
npm test                 # 78 tests, about 15 seconds
npm run dev              # http://localhost:8080 with the development message format allowed
```

Node 22.13 or newer. There is nothing to install.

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
