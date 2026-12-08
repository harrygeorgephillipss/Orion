# ADR 0003 — Calls through LiveKit

**Status:** accepted · server signalling implemented · app client not started

## Context

One-to-one and group voice/video calls need NAT traversal and, for groups,
a media server. Peer-to-peer WebRTC alone doesn't scale past a few people,
and running TURN and an SFU from scratch is a project of its own.

## Decision

Use **LiveKit** (open source, Apache-2.0; self-hosted or LiveKit Cloud) as
the media server. The EPISTO server rings participants over the WebSocket,
tracks call state and mints short-lived (2-hour) room tokens signed with the
LiveKit secret. Without `LIVEKIT_*` configured, joining returns
`503 calling_not_configured` and the app says calls aren't available.

## Consequences

- Media is encrypted in transit (DTLS-SRTP) to the LiveKit server, **which
  can access it**. Calls are therefore never described as end-to-end
  encrypted. LiveKit's insertable-streams E2EE, keyed through MLS, is the
  later path to that.
- The app needs the `livekit_client` package and a call UI; until then it
  shows call history only and never pretends to ring.
- A paid or self-hosted LiveKit deployment becomes a running cost.
