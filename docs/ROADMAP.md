# Roadmap

In order. Each milestone ends with the [feature status](FEATURE_STATUS.md)
updated and nothing described as working until it is.

## 0. First real-device run (now)

- Build the APK in CI and fix whatever the first compile surfaces.
- Sign up, sign in, recover and add a second passkey on a real phone against
  a deployed server. Fix anything the software authenticator didn't catch.
- Two phones: chats, requests, Stories, Notes, Circles.

## 1. End-to-end encryption (MLS)

- Rust crate wrapping **OpenMLS** (ciphersuite
  `MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519`), bound to Dart with
  `flutter_rust_bridge`, built for Android in CI.
- Device identity key and KeyPackages on first sign-in; top-ups when low.
- Every conversation becomes an MLS group of devices; Commits for adds,
  removals and periodic key updates; handling `stale_epoch` retries.
- MLS state encrypted at rest with a Keystore-held key.
- Safety numbers screen for comparing keys in person.
- Then: switch production to `EPISTO_ALLOW_DEV_PLAINTEXT=false` and
  `NODE_ENV=production`.

## 2. Attachments and voice notes

- Encrypt on the phone (AES-256-GCM, a fresh key per file sent inside the
  MLS message), upload ciphertext, 30-day server retention.
- Photo and video picker, document picker, recorder for voice notes.

## 3. Finish the app side of server features

- Close Friends and custom list editing, "selected people" audiences.
- Disappearing-message timer, mute, pins.
- Story archive and highlights, profile photos.
- Circle moderation tools: roles, approvals, bans, events, polls.
- Group and Circle invite links (create, share, open).
- Security activity in Settings, rename/remove passkeys.

## 4. Notifications

- Firebase Cloud Messaging **data-only** messages that just say "something
  arrived"; the app fetches and (with MLS) decrypts. No text, names or
  previews leave the server.

## 5. Calls

- LiveKit client in the app, ringing screen, call UI, missed-call entries.
- Then end-to-end encrypted media using LiveKit's insertable-streams E2EE,
  with keys distributed through MLS. Until then calls are labelled
  "encrypted in transit".

## 6. Ready for more people

- Review or replace the WebAuthn verifier ([SECURITY](SECURITY.md#authentication)).
- Moderation queue for reports, abuse contact, privacy policy and terms.
- Database backups, monitoring, an incident plan.
- If one server is no longer enough: Postgres, shared rate limits and
  WebSocket fan-out ([ADR 0004](adr/0004-sqlite-single-node.md)).

## Later

Vault (encrypted personal storage), Drafts, Memories; video Stories and
licensed music; iOS; a web client.
