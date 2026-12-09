# Architecture

```
 Android phone                                   Server (Node.js 22, one process)
┌──────────────────────────────┐   HTTPS JSON   ┌───────────────────────────────────┐
│ Flutter app                   │ ─────────────▶ │ HTTP router ── auth, rate limits  │
│  screens ── AppState          │                │   │                               │
│     │         │               │   WSS events   │   ├─ features/* (147 endpoints)    │
│  Repository ◀─┴─ RealtimeLink │ ◀───────────── │   ├─ WebSocket hub (/v1/ws)        │
│   ├ ApiRepository (server)    │                │   ├─ retention job (every minute)  │
│   └ LocalRepository (phone)   │                │   └─ SQLite (node:sqlite) + media  │
│  PasskeyService ─┐            │                └───────────────┬───────────────────┘
└──────────────────┼────────────┘                                │ tokens only
                   ▼                                             ▼
   Android Credential Manager                        LiveKit SFU (optional, for calls)
   (Google Password Manager)
```

## Server

`server/` is plain Node.js with **no runtime dependencies**: `node:http` for
the API, a small RFC 6455 WebSocket implementation, `node:sqlite` for storage
and `node:crypto` for everything cryptographic. Fewer dependencies means less
supply-chain risk and nothing to install on the host.

| Path | Role |
|---|---|
| `src/app.js` | Wires routes, authentication, rate limits, security headers, the WebSocket upgrade |
| `src/http/router.js` | Path matching; every route declares `auth: 'full' \| 'any' \| false` and an optional rate rule |
| `src/auth/` | Passkey ceremonies (`webauthn.js`), sessions, recovery codes, devices |
| `src/features/` | One module per area: profiles, connections, discover, keys (MLS directory), conversations, media, stories, notes, circles, calls, account, invites, web pages |
| `src/ws/` | WebSocket framing and the hub that fans events out to an account's devices |
| `src/db/` | Schema migrations and a thin synchronous wrapper |
| `src/jobs/retention.js` | Expiry: Stories, Notes, disappearing messages, attachments, sessions, missed calls |

**Concurrency.** `node:sqlite` is synchronous, so a transaction that contains
no `await` can't interleave with another request. Ordering guarantees —
message sequence numbers, one MLS Commit per epoch, idempotent sends — rely
on this. It also means **one server process**: see [ADR 0004](adr/0004-sqlite-single-node.md).

**Errors** are JSON: `{ "error": { "code": "stale_epoch", "message": "…", "details": {…} } }`.
The app maps codes to plain-language messages.

## App

`app/lib/` is organised by layer:

| Path | Role |
|---|---|
| `design/` | Tokens (monochrome palette, spacing, radii, type scale on Inter), theme, shared widgets |
| `core/models.dart` | Typed models parsed defensively from JSON |
| `core/repository.dart` | The interface every screen talks to |
| `core/api_repository.dart` | Real server: REST + realtime events |
| `core/local/local_repository.dart` | EPISTO on this phone only: the same interface over a local database, with sample people who reply; nothing is sent anywhere |
| `core/local/local_store.dart` | The on-phone SQLite database (`episto.db`): every write is a transaction |
| `core/local/media_store.dart` | Attachment and Story files in app storage; standard-quality photo encoding |
| `core/permissions.dart` | Camera, microphone and notification permissions, asked when needed |
| `core/notifier.dart` | Local message notifications, previews off by default |
| `core/app_state.dart` | Sign-in state, server address, theme, notifications; drives routing |
| `core/realtime.dart` | WebSocket with authentication in the first frame, ping, and back-off reconnects |
| `core/passkey_service.dart` | Android Credential Manager through the `passkeys` package |
| `app/router.dart` | `go_router`: five tabs in a `StatefulShellRoute`, full-screen routes on top |
| `features/` | Screens: intro, auth, chats (with attachments and voice), stories, notes, discover, circles, profile, settings (permissions, storage), calls, create |

Navigation follows the brief: **Chats, Stories, Discover, Circles, Profile**
with a central **Create** button; Calls open from the Chats toolbar; Notes sit
in a horizontal row at the top of Chats.

## Flows

### Sign-up with a passkey

```
App                                   Server                         Credential Manager
 │ POST /v1/auth/register/options ─▶   checks username, stores a
 │   {username, displayName}           one-time challenge (5 min)
 │ ◀─ publicKey options ─────────────
 │ create(options) ─────────────────────────────────────────────────▶ asks for screen lock,
 │ ◀─────────────────────────────────────────────────── attestation   makes a key pair
 │ POST /v1/auth/register/verify ──▶   verifies origin, RP ID hash,
 │   {credential}                      flags, challenge; creates the
 │                                     account, device and session
 │ ◀─ token, Episto ID, 10 recovery codes (shown once)
```

The token goes into Keystore-backed secure storage.

### Sending a message

1. The app shows the message at once as *sending*, tagged with a random
   `clientMsgId`.
2. `POST /v1/conversations/:id/messages` stores it with the next sequence
   number. A retry with the same `clientMsgId` returns the original instead
   of a duplicate.
3. The hub sends `message.new` to every other device of every member; the
   sender's own phone shows *sent*.
4. Receivers post receipts; the sender sees *delivered* and *read* (unless
   the reader turned read receipts off).
5. A device that was offline catches up with `GET …/messages?after=<seq>`.

With MLS the body becomes MLS ciphertext and the same path carries Commits
(`kind: "commit"`, one accepted per epoch) and Proposals. Today the body is
the `dev-plain-v0` development format — see [SECURITY](SECURITY.md).

### A Story

1. A photo is uploaded to `/v1/media?purpose=story` (type is checked by
   magic bytes, size limited), then `POST /v1/stories` sets audience and
   duration (6, 12, 24 or 48 hours).
2. Every read — the feed, a single Story, the media file — checks the
   audience and expiry on the server.
3. The retention job deletes expired Stories that aren't archived or in a
   highlight, with their media files.

### Discover

Suggestions are scored from **interests you picked** (two points each) and
**mutual connections** (up to five points), and always come with the reason
("You both follow Film photography and Jazz", "3 mutual connections").
Public Circles are matched by interest. Nothing else feeds it: no contact
upload, no location, no message contents. People can hide from search in
privacy settings; an exact Episto ID still finds them, because that ID is
something they chose to share.

### Circles

Roles are ranked `member < moderator < admin < owner` and checked on the
server for every action: moderators approve join requests, remove posts and
ban; admins also manage channels and roles; only the owner can hand over
ownership. Announcement channels accept posts from moderators and above.

### Calls

```
Caller app ── POST /v1/calls ──▶ server ── call.incoming ──▶ callee devices
Callee app ── POST /v1/calls/:id/join ──▶ server: checks membership,
                                        mints a 2-hour LiveKit token for this room
Callee app ── (LiveKit client, not built yet) ──▶ LiveKit SFU
```

Calls nobody answers within 45 seconds are marked missed the next time the
retention job runs (within a minute). Without `LIVEKIT_*` the join step returns
`503 calling_not_configured`.

## Realtime events

The app opens `wss://<server>/v1/ws` and sends `{"type":"auth","token":"…"}`
first. Events arrive as `{"type":"event","event":"message.new","data":{…}}`.
The full list is in [API](API.md#realtime-events).

## Android build

Only the customised files under `app/android/` are committed (manifest,
themes, launcher icons, ProGuard rule). CI runs `flutter create` to generate
the rest, then `app/tool/patch_android.py` sets `minSdk 28` and release
signing. This keeps the repository small and lets each Flutter release bring
its own up-to-date Gradle templates.
