# ADR 0002 — Passkeys first, no phone numbers or passwords

**Status:** accepted · server implemented and tested · not yet verified on a real phone

## Context

Phone numbers leak identity and enable SIM-swap takeovers; passwords get
phished and reused. The brief asks for passkey-first accounts on Android.

## Decision

- Accounts are created and used with **passkeys** through Android Credential
  Manager (Flutter `passkeys` package) and verified by the server as WebAuthn.
- Identity is a **username** (changeable, with look-alike protection) plus a
  permanent **Episto ID** (`EPI-XXXX-XXXX`, Crockford base32).
- Recovery: synced passkeys, then 10 single-use **recovery codes**. No email
  or SMS reset and no support-desk override.
- The verifier is written on `node:crypto` (no dependencies): discoverable
  credentials, user verification required, attestation `none`, ES256 /
  Ed25519 / RS256, signature-counter checks. The Android origin is derived
  from the APK signing certificate.

## Consequences

- Passkeys only work with a deployed HTTPS server whose
  `/.well-known/assetlinks.json` names the app and its signing certificate,
  so the APK must be signed with one permanent key (a CI workflow creates it).
- Changing the server's domain later breaks existing passkeys; people
  recover with a code.
- A hand-written verifier is security-critical code without outside review.
  It must be reviewed, or replaced with a maintained library such as
  SimpleWebAuthn, before a public launch.
- People who lose every passkey and every code lose the account. That is the
  price of having no reset path an attacker can use.
