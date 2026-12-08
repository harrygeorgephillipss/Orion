# ADR 0001 — End-to-end encryption with MLS, using OpenMLS

**Status:** accepted · server side implemented · client not started

## Context

EPISTO needs end-to-end encryption for one-to-one chats, groups and every
device a person owns, without inventing any cryptography. The candidates in
December 2026:

| Option | For | Against |
|---|---|---|
| **libsignal** | The Signal protocol, very well studied | AGPL-3.0; Signal states it is not supported for use outside its own apps; groups need extra machinery on top |
| **vodozemac** (Olm/Megolm) via `flutter_vodozemac` | Used by Matrix | Bindings are AGPL; a security disclosure against vodozemac in February 2026; Megolm's group design is weaker than MLS for removals |
| **MLS (RFC 9420) via OpenMLS** | IETF standard built for groups and multiple devices; forward secrecy and post-compromise security; OpenMLS is MIT-licensed, maintained and has had a third-party audit (SRLabs) | Needs a Rust bridge for Flutter; the server must order Commits |

## Decision

Use **MLS** through **OpenMLS**, bound to Dart with `flutter_rust_bridge`. The
EPISTO server is the MLS **Delivery Service** and stores only opaque
ciphertext, KeyPackages and device public keys.

Server rules: one MLS group per conversation with devices as members; a
strict per-conversation sequence; exactly one Commit accepted per epoch (a
late one gets `409 stale_epoch`); Welcome messages through a per-device
inbox; one-time KeyPackages plus a last-resort package per device.

## Consequences

- The server side exists and is tested; the client is the next milestone.
- Until then the app uses a clearly labelled development envelope that is
  **not** end-to-end encrypted, gated by `EPISTO_ALLOW_DEV_PLAINTEXT` and
  refused in production.
- Building Rust for Android in CI adds build time.
- Metadata (who, when, group membership) stays visible to the server.
