# Feature status

Every feature carries one of four labels. Nothing is called operational
unless it works end to end in this build.

- **Operational** — works in the app against the real server, and the server side is covered by tests.
- **Partial** — some of it works; the note says exactly which part.
- **Awaiting configuration** — built, but needs a service, credential or setting you must provide.
- **Not built** — designed or planned only.

"Server tested" means covered by `server/test` (78 tests, run in CI on Node 22
and 24). "Emulator tested" means the app was driven on an Android 14 (API 34)
emulator in CI: on-device integration tests through the real screens, plus the
signed release APK installed, updated, opened and used step by step
(`app/tool/e2e.sh`), with screenshots in the run log. The app has not yet been
confirmed on a physical phone.

_Last reviewed: 9 December 2026._

## On this phone (no server)

Without a server, EPISTO runs entirely on the phone: your profile, chats,
attachments, Notes, Stories and Circles are kept in a SQLite database and in
files in the app's private storage, and stay when the app is closed. The other
people are **samples** that reply to you; nothing is sent anywhere. A banner on
every screen and a note in every chat say so.

| Feature | Status | Notes |
|---|---|---|
| Set up with a name and username (no phone number) | Operational — emulator tested | A permanent-format Episto ID is made on the phone. No passkey: passkeys belong to a server account. |
| Chats, groups, requests, replies, receipts, typing | Operational — emulator tested | The sample people read and answer. |
| Photos (standard or full quality), videos, view once | Operational — emulator tested (photos via the picker); camera capture needs a phone | Standard quality re-encodes to 1600 px JPEG on the phone, which also drops location data. View-once media is deleted from storage once opened. |
| Documents | Operational — emulator tested | Any file type; open with another app or save a copy. |
| Voice messages | Operational — emulator tested | Recorded as AAC, with a waveform, playback speed and seeking. |
| Notifications | Operational while EPISTO is running | Shown by the phone itself; previews off by default ("New message"). There is no push service, so nothing arrives after the app is closed. |
| Permissions (camera, microphone, notifications) | Operational — emulator tested | Asked when needed; Settings → Permissions shows each and links to the phone's settings. No storage, contacts or location permission is ever requested. |
| Storage page, export, erase | Operational — emulator tested | Erase deletes the database and every file. |
| Stories expiry | Operational | Expired Stories and their photos are deleted from storage, not just hidden. |
| Custom stickers | Operational — emulator tested | Made from a photo (camera or gallery): pinch and drag to frame, circle, rounded or heart shape, white outline, a caption. Saved as 512 px PNGs in EPISTO's storage; a sent sticker is its own copy, so deleting either never affects the other. Received stickers can be saved to your own. |
| EPISTO's own stickers | Operational — emulator tested | Twelve original stickers drawn by the app (no image files, no third-party art); only the sticker's name travels in a message. The sample people answer a sticker with one. |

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
| App lock: EPISTO's own PIN | Operational — emulator tested | Settings → App lock. A 4 to 8 digit PIN separate from the phone's screen lock, kept only as a salted PBKDF2-HMAC-SHA256 hash in Android's Keystore-backed storage. Locks immediately or after 1, 5 or 30 minutes away; not while EPISTO's own camera, picker, share sheet or passkey prompt is open. Five free tries, then waits from 30 seconds to an hour. Forgotten PIN: start over (erases EPISTO on the phone). See SECURITY.md → App lock. |
| App lock: fingerprint | Partial — not yet tried on a phone | Built on Android's own fingerprint prompt (BiometricPrompt, through `local_auth`), fingerprint only: it never offers the phone's screen lock instead. It uses whichever sensor the phone has, in the screen or on the back. Any fingerprint saved on the phone can open EPISTO. The emulator has no fingerprint to test it with. |
| Hide EPISTO in recent apps | Operational | Optional, with the app lock: Android's FLAG_SECURE, which also blocks screenshots and screen recording in EPISTO. |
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
| Photos, videos, files, voice notes in chats | Not built with a server | Work fully on this phone (see above). With a server they need client-side encryption before upload, which comes with the MLS client; the app says so. |
| Presence (online / last seen) | Operational | Green dot online, grey offline. Can be hidden in privacy settings. |
| Mute | Partial | Server only. |
| Push notifications | Not built | Planned as data-only pushes that never carry message text. Local notifications (previews off by default) appear while the app is running. |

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
| Animated intro | Operational — emulator tested | Plays on first open; Settings → Play the intro again. Honors the system's "remove animations" setting. |
| Dark and light themes | Operational | Monochrome design; presence is the only colour. |
| Vault, Drafts, Memories | Not built | |
| iOS | Not built | The Flutter code is cross-platform, but nothing has been configured or tested for iOS. |
| Web client | Not built | |
