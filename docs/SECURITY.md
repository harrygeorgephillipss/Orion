# Security

This document says what EPISTO protects **today**, what it is designed to
protect once the remaining pieces ship, and what it does not protect at all.
When the two differ, the difference is stated.

## The short version

- **Messages and attachments are not end-to-end encrypted in this build.**
  They travel over HTTPS, but the app sends them in a labelled development
  format (`dev-plain-v0`): base64-encoded JSON, and attachments as plain
  files, that whoever runs the server (and the hosting provider) can read.
  Every chat in the app says "Not end-to-end encrypted yet", with the details
  a tap away. Don't use it for anything you wouldn't want the server's owner
  to see.
- The server side of end-to-end encryption (MLS, RFC 9420) is built and
  tested. The app's MLS client is the next milestone ([ROADMAP](ROADMAP.md)).
- Calls, when configured, are encrypted in transit to the LiveKit media
  server, which can access the audio and video. They are not end-to-end
  encrypted and are never described that way.
- There are no phone numbers and no passwords. Accounts are protected by
  passkeys, which can't be phished or reused on another site; phones that
  can't make a passkey use a device key (a random secret kept in the phone's
  secure storage) instead. Recovery codes cover a lost phone.

## Threat model

### What we protect

| Asset | Why it matters |
|---|---|
| Private message contents | The core promise of a messenger |
| Who talks to whom, and when | Reveals relationships even without contents |
| Account control | Impersonation, harassment, reading someone's chats |
| Stories, Notes and profiles shown to chosen audiences | Must not leak beyond the audience or past expiry |
| The social graph and interests | Sensitive in aggregate; must not be used beyond Discover |

### Who we defend against

| Adversary | Defences today | Gaps |
|---|---|---|
| **Network attacker** (public Wi-Fi, ISP) | HTTPS/WSS only — the app refuses `http://` servers except local development addresses. WebSocket tokens are sent in the first frame, not the URL, so they don't end up in proxy logs. | Certificate pinning is not used. |
| **Account takeover** (phishing, SIM swap, password reuse) | Passkeys are bound to the server's domain, require the phone's screen lock (user verification), and there is no phone number or password to steal. Recovery codes are rate-limited (5 per hour per address and per username). | The WebAuthn verifier has not been independently reviewed (see below). |
| **Other users** (stalking, harassment, enumeration) | Message requests with a 3-message limit, blocks, privacy settings, presence visible to connections only, Story audiences enforced on every read, landing pages that never reveal whether an account exists, rate-limited lookups. | No moderator tooling yet; reports are stored but nobody reviews them. |
| **Lost or stolen phone** | Passkeys need the phone's unlock. EPISTO's own app lock (PIN or fingerprint) guards the app. Sessions and devices — and with them a device key — can be signed out remotely. Tokens and device keys are stored in Keystore-backed secure storage; Android backup is disabled for the app. | A device key does not check who holds the phone; use the app lock. |
| **Database leak** | Session tokens are stored as SHA-256 hashes, recovery codes as scrypt hashes, passkeys as public keys only. IP addresses are never written to the database. | **Development-format messages are readable**, as are profiles, Stories, Notes, Circle posts and the social graph. |
| **Malicious or compromised server operator** | Today: very little — see the access table. With the MLS client: no access to message or attachment contents. | Metadata stays visible. Key verification (safety numbers) and key transparency are not built, so a malicious server could in future substitute a device key unnoticed. |
| **Impersonation** | Usernames are compared on a "skeleton" that folds look-alikes (`0/o`, `1/l/i`, `rn/m`, `vv/w`, `_` and `.`); reserved names; old names held for 14 days after a change and 30 days after deletion; a permanent Episto ID that never changes. | No verified badges. |

Out of scope for now: a compromised phone operating system, traffic analysis
by a global observer, large-scale denial of service.

## What the server can and cannot access

| Data | Server can read it? | Notes |
|---|---|---|
| Message text — **this build** (`dev-plain-v0`) | **Yes** | Stored as base64 JSON in the `messages` table. |
| Message text — with the MLS client | No | Ciphertext only; the server holds no keys. |
| Message metadata: sender, conversation, time, size, order | Yes | Needed to deliver messages. |
| Group membership, roles, titles | Yes | |
| Attachments — **this build** | **Yes** | Uploaded as plain files (photos, videos, voice, documents, your own stickers). Kept 30 days; view-once ones deleted once everyone opened them. EPISTO's built-in stickers travel as a name only. |
| Attachments — with the MLS client | No | Will be encrypted on the phone before upload. |
| Stories, Notes, Circle posts, profiles | Yes | These are audience-controlled, not end-to-end encrypted. The server enforces the audience. |
| Passkey private keys | No | They never leave the phone's credential manager. |
| Passkey public keys, credential IDs, counters | Yes | Needed to verify sign-ins. |
| Session tokens | No | Only SHA-256 hashes are stored. |
| Device keys | No | Only SHA-256 hashes are stored. |
| Recovery codes | No | Only scrypt hashes are stored. |
| IP addresses | Briefly, in memory | Used for rate limiting; never stored in the database or logs. |
| Interests | Yes | Only the ones you choose; used for Discover. |
| Address book | Never requested | Discovery doesn't use contacts. |
| Location | Never requested | |
| Call audio and video | Not the EPISTO server | The LiveKit server, if you configure one, relays and can access the media. |

Private message contents are never used for Discover, interests or anything
else — and once MLS ships, the server could not use them if it tried.

## Authentication

**Passkeys (WebAuthn).** The relying-party ID is the server's domain. For
every ceremony the server checks:

- a one-time challenge, valid for 5 minutes and deleted when used;
- the ceremony type and an exact origin from the allowlist — the server's own
  HTTPS origin and `android:apk-key-hash:<SHA-256 of the APK signing
  certificate>`, which the server derives from `EPISTO_ANDROID_CERT_SHA256`;
- the RP ID hash, the user-presence flag and the **user-verification flag**
  (the phone's screen lock or biometrics);
- discoverable credentials only, with ES256, Ed25519 or RS256 keys;
- the signature counter: a counter that fails to increase is rejected as a
  possible cloned authenticator;
- attestation is `none`: EPISTO makes no decision based on the authenticator's
  make. Backup flags are recorded so the app can show whether a passkey syncs.

> **Caveat.** The WebAuthn verifier (`server/src/auth/webauthn.js`, with the
> CBOR decoder in `server/src/lib/cbor.js`) was written for this project on top
> of `node:crypto` so the server has no runtime dependencies. It follows the
> verification steps in the WebAuthn specification and is tested against a software
> authenticator, but it has **not** been independently reviewed or tested with
> real phones yet. Before a public launch, have it reviewed or replace it with
> a maintained library such as SimpleWebAuthn ([ADR 0002](adr/0002-passkeys-first.md)).
> It implements a standard protocol with standard primitives — there is no
> custom cryptography anywhere in EPISTO.

### Device keys

Passkeys need Google Play services, a Google account and a screen lock, and
some phones' passkey services fail. So that EPISTO works on every phone, an
account can also be created — or recovery finished — with a **device key**:
32 random bytes made by the app (`Random.secure`), kept in the phone's
Keystore-backed secure storage, and sent to the server only over HTTPS, which
keeps only their SHA-256 (`server/src/auth/device-keys.js`).

- It is a credential the app holds, like a refresh token — not a device
  fingerprint: nothing about the phone's hardware or identifiers goes into it.
- It signs in only the device it was registered for, and stops working when
  that device is removed (Settings → Devices, or signing out, which revokes
  the device).
- Passkey accounts get one too after signing in, so their sessions renew
  without a passkey prompt every 90 days.
- Unlike a passkey it does not ask for the screen lock: anyone who can open
  EPISTO on that phone is signed in. The app lock covers this.
- It is gone if the app is uninstalled or its data cleared. Recovery codes
  bring the account back; for an account without a passkey they are the only
  way. A passkey can be added later in Settings.

`EPISTO_ALLOW_DEVICE_KEYS=false` makes a server accept passkeys only.

**Sessions.** Signing in creates a device record and a session. The token is
256 random bits; the server stores only its SHA-256 hash. Sessions last 90
days (configurable), can be revoked from Settings, and are revoked when a
device is removed. A recovery session (below) is limited to adding a passkey.

**Rate limits** (per address unless noted): 600 requests a minute overall;
20 sign-in attempts a minute; 10 sign-ups an hour; 5 recovery attempts an hour
per address and per username; 120 messages a minute per account; lookups 60 a
minute per account. Limits live in memory, so they reset when the server
restarts and don't span several server instances.

## Recovery model

1. **Synced passkeys first.** Passkeys saved in Google Password Manager sync
   to the person's other Android phones, so a new phone signed in to the same
   Google account can usually sign straight in.
2. **Recovery codes.** At sign-up the app shows 10 single-use codes once.
   They can be regenerated in Settings, which cancels the old set.
3. **Using a code** (username + code) gives a 15-minute *recovery session*
   whose only power is registering a new passkey or a new device key. When
   that succeeds the session becomes normal, a fresh set of codes is issued,
   the event is logged and the account's other devices get a "recovery used"
   alert.
4. After recovering, remove the lost phone in Settings → Devices and its
   passkey in your password manager.

There is deliberately **no** support-desk, email or SMS reset: those are the
paths attackers use. If every passkey and every code is lost, the account
cannot be recovered. Once MLS ships, a recovered account starts a new
encrypted history; older messages stay on the devices that received them.

## End-to-end encryption design (MLS)

Chosen over the alternatives in [ADR 0001](adr/0001-mls-openmls.md). The
server is the MLS **Delivery Service**; the app will use OpenMLS (Rust) via
`flutter_rust_bridge`.

### Key lifecycle

| Key | Created | Stored | Shared | Ends |
|---|---|---|---|---|
| Device signature key (MLS identity) | On the phone at first sign-in | Phone (Android Keystore-wrapped) | Public half via `PUT /v1/devices/current/identity`; contacts get `device.identity_changed` when it changes | Device revoked or app reinstalled |
| KeyPackages | On the phone, in batches | Private parts on the phone; public parts on the server | One-time packages are handed out once each; a last-resort package is reused only when none are left | Deleted by the server 30 days after being claimed; the app tops up when its count runs low |
| Group epoch secrets | Each Commit (member added/removed, key update) | Phone only | Never leave the phone | Replaced every epoch: this is what gives forward secrecy and post-compromise security |

Server rules that make this safe to run on a simple server:

- Every conversation, one-to-one included, is an MLS group whose members are
  **devices**, so each phone has its own keys.
- Messages in a conversation get a strict sequence number; clients apply
  Commits in that order.
- Exactly one Commit is accepted per epoch. A late Commit gets `409
  stale_epoch` with the current epoch, and its sender must process the
  winning Commit and retry.
- Welcome messages for newly added devices go through a per-device inbox.
- Revoking a device stops delivery to it immediately; the remaining members'
  apps must Commit a Remove for that device.

Not built yet: the client itself, encrypted attachments, safety numbers (key
verification between two people), key transparency.

### The development envelope

`dev-plain-v0` exists so the app could be built, tested and used before the
MLS client. It is accepted only when `EPISTO_ALLOW_DEV_PLAINTEXT=true`, and
the server **refuses to start** with that setting when `NODE_ENV=production`.
EPISTO's own deployment (`server/wrangler.jsonc`) has it on, because the app
can't encrypt yet: messages and attachments are protected in transit (HTTPS)
and by the server's access rules, not end to end. While it is on, the app
labels every chat, Settings says so, the server's status page says messages
are not end-to-end encrypted, and data exports say the same. When the MLS
client ships, it will label any development-format message instead of
presenting it as encrypted.

## Data classification and retention

| Class | Examples | Handling |
|---|---|---|
| **Secret** — never leaves the phone | Passkey private keys, future MLS private keys | Platform credential manager / Keystore |
| **Secret shown once** | Recovery codes, session tokens | Server keeps only scrypt / SHA-256 hashes |
| **Private content** | Messages, Stories, Notes, Circle posts, reports | Messages: readable in this build, ciphertext with MLS. Others: server-enforced audiences |
| **Personal data** | Username, name, bio, interests, connections, follows, blocks, lists, devices, security log, privacy settings | Visible to the person; exported on request; deleted with the account |
| **Public** | Username, Episto ID, `assetlinks.json` | |
| **Operational** | Rate-limit counters, logs | Memory only / no contents |

Retention is enforced by the server — a retention job runs every minute (every
five on Cloudflare), and
reads check expiry too, so nothing lingers until the job runs:

| Data | Rule |
|---|---|
| Stories | Hidden from everyone but the owner at expiry (6–48 h). Kept in the owner's private archive by default; without the archive they are deleted, media included. Deleted Stories are purged after a day. |
| Notes | Expire after 24 h; purged 7 days later. |
| Disappearing messages | Contents dropped at expiry. |
| Message attachments | Deleted after 30 days; view-once ones as soon as every other member has downloaded them (each member can download a view-once file once). |
| Sign-in challenges | Deleted an hour after they expire. |
| Sessions | Deleted 30 days after they expire or are revoked. |
| Claimed KeyPackages | Deleted after 30 days. |
| Invite links | Deleted a day after they expire or are revoked. |
| Deleted accounts | Removed immediately with everything keyed to them; their sent messages and Circle posts are wiped; the username is held for 30 days. |
| Call records | Kept for call history (no media is ever stored). |

## App lock

EPISTO can be locked with its own PIN (Settings → App lock), separate from the
phone's screen lock, so someone who knows the phone's PIN or picks up an
unlocked phone still can't open EPISTO.

- **Storage.** The PIN is never stored. EPISTO keeps a PBKDF2-HMAC-SHA256 hash
  (random 16-byte salt, 30,000 rounds, computed off the UI thread) in
  `flutter_secure_storage`, which encrypts it with a key held in the Android
  Keystore. The implementation is checked against the published PBKDF2 test
  vectors (`app/test/pin_hash_test.dart`). Comparison is constant-time.
- **Guessing.** Five free tries, then each wrong PIN waits longer: 30 seconds,
  1, 5 and 15 minutes, then an hour. The count survives restarting the app.
- **Fingerprint.** Optional. Android only lets apps use the sensor through its
  own prompt (BiometricPrompt via `local_auth`), which uses whichever sensor the
  phone has. EPISTO asks for fingerprints only (`biometricOnly`), so the prompt
  never falls back to the phone's screen lock; EPISTO's PIN is the other way
  in. EPISTO learns only whether the check passed. Any fingerprint saved on the
  phone can open EPISTO, and the settings screen says so.
- **What it covers.** The lock covers every screen; the screens underneath keep
  their state but are not drawn, can't be touched or reached by screen readers,
  and Back leaves the app. Optionally, FLAG_SECURE keeps EPISTO out of the
  recent-apps preview and out of screenshots. Notifications still follow the
  message-preview setting (off by default), and the app warns when previews are
  on.
- **Limits.** App lock is access control, not encryption: the on-phone
  database is protected by Android's app sandbox and file encryption, not by the
  PIN. A 4 to 8 digit PIN cannot resist someone who has taken over the phone
  itself (root access), because so few PINs exist. The settings screen says
  this in plain words.
- **Forgotten PIN.** There is no reset, because no one can read the PIN back.
  "Forgot PIN?" offers to start over, which erases everything EPISTO keeps on
  the phone (and signs out of a server account) before turning the lock off,
  so starting over never opens the old data.

## Logs, analytics and notifications

- Logs are structured JSON: start-up, errors (message plus four stack lines)
  and, at debug level, one line per request with the route pattern, status
  and duration. No request bodies, tokens, IP addresses or message contents.
- The app contains no analytics or advertising SDKs and no crash reporter.
- Push notifications are not built. When they are, they will be data-only
  "something arrived" signals with no message text, sender name or preview.

## Before any public launch

1. Ship the MLS client and remove `EPISTO_ALLOW_DEV_PLAINTEXT`.
2. Review or replace the WebAuthn verifier; test passkeys on several real phones.
3. Add safety numbers (key verification).
4. Encrypt attachments on the phone.
5. Database backups and disk encryption at the host; a written incident plan.
6. Moderation tools, an abuse contact, a privacy policy and terms.
7. Move rate limits to shared storage if running more than one instance.
8. Commit `pubspec.lock`, pin GitHub Actions to commit SHAs.

## Reporting a problem

Open a private security advisory on the GitHub repository rather than a public
issue.
