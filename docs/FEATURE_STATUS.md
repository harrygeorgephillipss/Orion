# Feature status

Every feature carries one of four labels. Nothing is called operational
unless it works end to end in this build.

- **Operational** — works in the app against the real server, and the server side is covered by tests.
- **Partial** — some of it works; the note says exactly which part.
- **Awaiting configuration** — built, but needs a service, credential or setting you must provide.
- **Not built** — designed or planned only.

"Server tested" means covered by `server/test` (78 tests, run in CI on Node 22
and 24). The Flutter app has unit and widget tests, but **no part of the app
has been run on a real phone yet**: the first APK build may surface problems.

_Last reviewed: 8 December 2026._

## Accounts and security

| Feature | Status | Notes |
|---|---|---|
| Sign up with a passkey (no phone number, no password) | Awaiting configuration | Server verifier tested with a software authenticator (ES256, Ed25519, RS256; UV required). On Android it needs a deployed HTTPS server, `EPISTO_ANDROID_CERT_SHA256`, and an APK signed with a stable key. Not yet tried on a real device. |
| Sign in with a passkey | Awaiting configuration | As above. Signature counters are checked for cloned authenticators. |
| Username (changeable) + permanent Episto ID | Operational | Look-alike protection (`0/o`, `1/l/i`, `rn/m`, `vv/w`, `_`/`.`), reserved words, 14-day change cooldown, old names held 14 days for their owner. Deleted accounts' names are held 30 days. |
| Recovery codes | Operational | 10 single-use codes, shown once, stored as scrypt hashes. Recovery gives a restricted session whose only power is adding a new passkey. |
| Add more passkeys | Operational | Settings → Passkeys. Renaming and removing are server-only for now. |
| Sessions and devices (list, sign out remotely) | Operational | |
| Security activity log | Partial | Recorded by the server and returned by `/v1/security/events`; not shown in the app yet. |
| Data export | Operational | Settings → Export copies JSON. Message contents are not included. |
| Delete account | Operational | Wipes sent messages and Circle posts, hands owned groups/Circles on, removes media files. |

## Chats

| Feature | Status | Notes |
|---|---|---|
| One-to-one chats | Operational — **not end-to-end encrypted** | Uses the `dev-plain-v0` development format: base64 JSON the server could read. Every chat shows "Not end-to-end encrypted yet (development build)". |
| End-to-end encryption (MLS, RFC 9420) | Partial | Server side is built and tested: KeyPackage directory (one-time + last-resort), device identity keys, per-conversation ordering, one Commit per epoch, Welcome inbox. **The app has no MLS client yet.** |
| Group chats | Operational — not end-to-end encrypted | Create, add members, owner/admin roles on the server. Group settings screens are limited in the app. |
| Message requests | Operational | Strangers land in Requests; at most 3 messages before you accept. Who can message you is a privacy setting. |
| Delivery and read receipts | Operational | Read receipts can be turned off. |
| Typing indicators | Operational | |
| Replies | Operational | |
| Delete for everyone | Operational | Sender, or group admins. |
| Pinned messages | Partial | Server only. |
| Disappearing messages | Partial | Server enforces expiry (5 min to 90 days); there is no switch for it in the app yet. |
| Photos, videos, files, voice notes in chats | Not built | Upload storage exists on the server; client-side encryption of attachments comes with the MLS client. The app says "coming". |
| Presence (online / last seen) | Operational | Green dot online, grey offline. Can be hidden in privacy settings. |
| Mute | Partial | Server only. |
| Push notifications | Not built | Planned as data-only pushes that never carry message text. Until then, messages arrive while the app is open. |

## Stories and Notes

| Feature | Status | Notes |
|---|---|---|
| Text and photo Stories | Operational | |
| Audiences: Everyone, Connections, Close Friends, custom lists, selected people | Partial | The server enforces all five on every read, including media downloads (tested). The app offers Everyone, Connections and Close Friends, but can't yet edit who is on Close Friends, make custom lists or pick individual people. |
| Durations 6 / 12 / 24 / 48 hours | Operational | Expiry is enforced by the server's retention job and in every query, not hidden by the app. |
| Viewers list, reactions, polls, private replies | Operational | Replies open a chat with the author. |
| Story archive and highlights | Partial | Server side complete; the app shows highlights on profiles but cannot make them yet. |
| Video Stories, stickers, music | Not built | Music will only come from a licensed service or the person's own files. |
| Notes (short status at the top of Chats) | Operational | 24 hours, audience-controlled. |

## Discover, profiles and Circles

| Feature | Status | Notes |
|---|---|---|
| Search by username, Episto ID or name | Operational | |
| Interest-based suggestions with reasons | Operational | Uses interests you choose and mutual connections only. No contact upload, no location, no message contents. |
| Hide a suggestion | Operational | |
| Connections, follows, blocks, reports | Operational | Reports are stored; there is no moderator review tool yet. |
| Profile editing (name, bio, interests) | Operational | Profile photos are server-only for now. |
| Invitation link | Operational | `https://<server>/u/<username>` opens a page with an "Open in EPISTO" button. |
| Group and Circle invite links | Partial | Server only; the app can't create or open them yet. |
| Circles: create, join, channels, posts, reactions | Operational | Not end-to-end encrypted (Circles are community spaces); the app says so when you create one. |
| Circle roles, bans, approvals, events, polls | Partial | Enforced by the server and tested; the app shows posts and channels but not the moderation tools. |

## Calls (EPISTO CONNECT)

| Feature | Status | Notes |
|---|---|---|
| Ringing, join/decline/leave, call history | Partial | Server signalling tested. The app shows call history only. |
| Voice and video media | Awaiting configuration + not built | Needs a LiveKit server (`LIVEKIT_*`), **and** the app's calling client is not written. Starting a call in the app explains this instead of ringing. |
| End-to-end encrypted calls | Not built | Calls are encrypted in transit to the media server only. They are never described as end-to-end encrypted. |

## Other

| Feature | Status | Notes |
|---|---|---|
| Demo mode | Operational | Sample people and chats on the phone only, with a permanent "Demo mode" banner. |
| Dark and light themes | Operational | Monochrome design; presence is the only colour. |
| Vault, Drafts, Memories | Not built | |
| iOS | Not built | The Flutter code is cross-platform, but nothing has been configured or tested for iOS. |
| Web client | Not built | |
