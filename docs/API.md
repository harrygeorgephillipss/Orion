# API

Base URL: your server, e.g. `https://episto-xyz.onrender.com`. All bodies are
JSON (`Content-Type: application/json`, at most 256 KB) except media uploads.

**Authentication.** `Authorization: Bearer <token>`. Routes are *full* (a
normal session) unless marked: **public** (no token) or **any** (a recovery
session is enough).

**Errors.** `{"error": {"code": "…", "message": "…", "details": {…}}}` with an
HTTP status. Rate-limited calls return `429` with `Retry-After`.

The server's own tests (`server/test/*.test.js`) are the most precise
examples of every call below.

## Web

| Method & path | |
|---|---|
| `GET /` public | Status page (setup checklist outside production) |
| `GET /u/:handle` public | Landing page for a shared profile link; never reveals whether the account exists |
| `GET /healthz` public | `{ok, time}` |
| `GET /.well-known/assetlinks.json` public | Digital Asset Links for passkeys |

## Accounts and sign-in

| Method & path | |
|---|---|
| `GET /v1/usernames/:username/available` public | `{available, reason}` — `taken`, `held`, `reserved`, `too_short`… |
| `POST /v1/auth/register/options` public | `{username, displayName}` → WebAuthn creation options |
| `POST /v1/auth/register/verify` public | `{credential, deviceName, platform}` → `{token, account, deviceId, recoveryCodes}` |
| `POST /v1/auth/login/options` public | → WebAuthn request options (discoverable credentials) |
| `POST /v1/auth/login/verify` public | `{credential, deviceName, platform}` → `{token, account, deviceId}` |
| `POST /v1/auth/recovery` public | `{username, code}` → 15-minute recovery session |
| `POST /v1/auth/passkeys/options`, `…/verify` any | Add a passkey; with a recovery session this completes recovery |
| `GET /v1/auth/passkeys` · `PATCH`/`DELETE /v1/auth/passkeys/:id` | List, rename, remove (the last one can't be removed) |
| `GET /v1/auth/recovery-codes` · `POST …/regenerate` | Remaining count · new set |
| `POST /v1/auth/logout` any | |
| `GET /v1/sessions` · `DELETE /v1/sessions/:id` | |
| `GET /v1/devices` · `DELETE /v1/devices/:id` | Revoking a device ends its sessions and deletes its KeyPackages |
| `GET /v1/security/events` | Sign-ins, passkeys added, recovery used… |

## Me and profiles

| Method & path | |
|---|---|
| `GET /v1/me` · `PATCH /v1/me` | Name, bio, links, avatar |
| `PATCH /v1/me/privacy` | Who can message, find, see presence, read receipts, profile visibility… |
| `PUT /v1/me/interests` · `GET /v1/interests/catalog` | |
| `POST /v1/me/username` | 14-day cooldown; the old name is held for you |
| `GET /v1/me/invite` | `{url, deepLink, username, epistoId}` |
| `GET /v1/me/export` · `POST /v1/me/delete` | Delete needs `{confirmUsername}` |
| `GET /v1/accounts/:id` · `…/by-username/:u` · `…/by-episto-id/:eid` | Profile as visible to you |
| `GET /v1/accounts/:id/devices` · `…/notes` | A contact's device keys (for MLS) · their Notes |
| `GET /v1/presence?ids=a,b` | Online status of connections who share it |

## People

| Method & path | |
|---|---|
| `GET/POST /v1/connections/requests` · `POST …/:accountId/accept` · `…/decline` · `DELETE …/:accountId` | Connection requests |
| `GET /v1/connections` · `DELETE /v1/connections/:accountId` | |
| `POST`/`DELETE /v1/follows/:accountId` | Follow public profiles |
| `GET /v1/blocks` · `POST`/`DELETE /v1/blocks/:accountId` | |
| `POST`/`DELETE /v1/mutes/:accountId` | |
| `POST /v1/reports` | `{targetType, targetId, reason, details?}` |
| `GET/POST /v1/lists` · `PUT /v1/lists/:id/members` · `DELETE /v1/lists/:id` | Close Friends and custom audience lists |
| `GET /v1/discover/search?q=` · `/people` · `/circles` · `POST /v1/discover/dismiss` | |

## Encryption directory (MLS Delivery Service)

| Method & path | |
|---|---|
| `PUT /v1/devices/current/identity` | This device's MLS signature public key |
| `POST /v1/devices/current/key-packages` · `GET …/count` | Upload one-time and last-resort KeyPackages |
| `POST /v1/key-packages/claim` | `{accountIds}` → one KeyPackage per device |
| `GET /v1/devices/current/inbox` · `POST …/inbox/ack` | Welcome messages for this device |

## Conversations

| Method & path | |
|---|---|
| `GET /v1/conversations?filter=inbox\|requests\|archived` | |
| `POST /v1/conversations/direct` · `…/group` | |
| `GET`/`PATCH /v1/conversations/:id` | Title, photo, disappearing timer, who can send or edit |
| `PATCH /v1/conversations/:id/me` | Mute, archive |
| `POST …/:id/accept` · `…/decline` | Message requests |
| `POST …/:id/members` · `PATCH`/`DELETE …/members/:accountId` | Group membership and roles |
| `GET …/:id/messages?after=<seq>` or `?before=<seq>` | |
| `POST …/:id/messages` | `{clientMsgId, scheme: "mls"\|"dev-plain-v0", kind?, epoch?, ciphertext}` |
| `DELETE …/:id/messages/:messageId` | Delete for everyone |
| `POST …/:id/receipts` | `{deliveredSeq?, readSeq?}` — never moves backwards |
| `POST …/:id/welcome` | MLS Welcome for newly added devices |
| `GET/POST …/:id/pins` · `DELETE …/pins/:messageId` | |
| `POST …/:id/invites` | Group invite link |

## Media

| Method & path | |
|---|---|
| `POST /v1/media?purpose=story\|message\|avatar\|circle` | Raw body with the file's `Content-Type`; contents must match the type |
| `GET /v1/media/:id` | Served only to people allowed to see what it's attached to |

## Stories and Notes

| Method & path | |
|---|---|
| `POST /v1/stories` | `{kind, text\|mediaId, audience, listId?, selectedIds?, durationHours, style?, poll?}` |
| `GET /v1/stories/feed` · `/archive` · `GET`/`DELETE /v1/stories/:id` | |
| `POST …/:id/view` · `…/react` · `…/poll` · `…/reply-target` · `GET …/:id/viewers` | |
| `POST /v1/highlights` · `GET`/`DELETE /v1/highlights/:id` | |
| `GET /v1/notes/tray` · `POST /v1/notes` · `PATCH`/`DELETE /v1/notes/:id` · `POST …/:id/reply-target` | |

## Circles

| Method & path | |
|---|---|
| `GET`/`POST /v1/circles` · `GET`/`PATCH`/`DELETE /v1/circles/:id` | |
| `POST …/:id/join` · `…/leave` · `GET …/:id/members` | |
| `PATCH`/`DELETE …/members/:accountId` · `POST …/members/:accountId/approve` | Roles, removal, approvals |
| `POST`/`DELETE …/:id/bans/:accountId` | |
| `POST …/:id/channels` · `DELETE …/channels/:channelId` | |
| `GET`/`POST …/channels/:channelId/posts` | |
| `PATCH`/`DELETE /v1/circle-posts/:postId` · `…/pin` · `…/reactions` · `GET …/replies` | |
| `GET`/`POST …/:id/events` · `…/polls` · `POST /v1/circle-polls/:pollId/vote` | |
| `GET …/:id/stories` · `POST …/:id/invites` | |

## Invites

| Method & path | |
|---|---|
| `GET /v1/invites/:token` · `POST …/accept` | Preview and join a group or Circle |
| `DELETE /v1/invites/by-id/:inviteId` | Revoke |

## Calls

| Method & path | |
|---|---|
| `GET /v1/calls/config` | `{configured, provider, endToEndEncrypted: false}` |
| `POST /v1/calls` | `{conversationId, kind: "voice"\|"video"}` — rings the other members |
| `POST /v1/calls/:id/join` | `{url, token, room}` for LiveKit, or `503 calling_not_configured` |
| `POST …/:id/decline` · `…/leave` · `…/end` | |
| `GET /v1/calls/history` | |

## Realtime events

Connect to `wss://<server>/v1/ws` and send `{"type":"auth","token":"…"}`.
The server answers `{"type":"ready"}`, then events as
`{"type":"event","event":"<name>","data":{…}}`. Send `{"type":"ping"}` to keep
the link alive and `{"type":"typing","conversationId":"…"}` while typing.

| Event | When |
|---|---|
| `message.new`, `message.deleted`, `receipt`, `typing` | Conversation activity |
| `conversation.new`, `conversation.updated`, `conversation.request_accepted`, `conversation.members_added`, `conversation.member_removed`, `conversation.pins_changed` | Conversation changes |
| `device.inbox`, `device.identity_changed`, `device.revoked` | MLS and device keys |
| `connection.requested`, `connection.accepted` | People |
| `story.mention`, `story.reaction` | Stories |
| `circle.post`, `circle.event`, `circle.joined`, `circle.join_requested` | Circles |
| `call.incoming`, `call.participant_joined`, `call.participant_left`, `call.declined`, `call.ended`, `call.missed` | Calls |
| `security.new_login`, `security.passkey_added`, `security.recovery_used` | Account security alerts |

Close code `4003` means the token is no longer valid.
